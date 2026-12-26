import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kMiddleMouseButton, kSecondaryButton;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart' show noteTagsMax;
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/context_menu.dart'
    show KapyMenuActionRow, PopoverAtSpot;
import 'package:kapy_notes/ui/editor/note_header.dart' show NoteMetaRow;
import 'package:kapy_notes/ui/editor_panes.dart' show NoteDragFeedback;
import 'package:kapy_notes/ui/folders_ui.dart';
import 'package:kapy_notes/ui/note_tabs.dart' show NoteTabRow;
import 'package:kapy_notes/ui/notes_list.dart'
    show NoteListRowFace, NotesFilterChip, NotesGroupHeading;
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:kapy_notes/ui/page_pane.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore, openNoteBody, pressShortcut;
import 'golden_test.dart'
    show
        goldenDays,
        goldenFolders,
        goldenNotes,
        goldenPrefs,
        goldenTags,
        pumpForGolden;
import 'kapy_icon_finder.dart';
import 'support/confirm_buttons.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  test('the tree lists folders by name, each open one with its own folders '
      'and then its notes; a count takes in what its folders hold; a note '
      'in no folder and a drawing never show', () async {
    final store = MemoryStore();
    final notes = NotesStore(store);
    await notes.load();
    final folders = FolderStore(store);
    final work = folders.create('Work')!;
    final clients = folders.create('Clients', parentId: work.id)!;
    final acme = folders.create('Acme', parentId: clients.id)!;
    folders.create('Personal');
    final call = notes.create(body: 'Call with Arjun');
    final kickoff = notes.create(body: 'Acme kickoff');
    notes.create(body: 'Dentist');
    final sketch = notes.create(drawing: true);
    folders.file([call.id, sketch.id], clients.id);
    folders.file([kickoff.id], acme.id);

    List<String> lines(Set<String> open) => [
      for (final line in folderLines(folders.tree, notes.notes, open))
        switch (line) {
          FolderLine(:final folder, :final count, :final open, :final empty) =>
            '${folder.name} $count'
                '${open ? ' open' : ''}${empty ? ' empty' : ''}',
          NoteLine(:final note, :final depth) => '${note.title} at $depth',
        },
    ];

    expect(lines({}), ['Personal 0 empty', 'Work 2']);
    expect(lines({work.id, clients.id}), [
      'Personal 0 empty',
      'Work 2 open',
      'Clients 2 open',
      'Acme 1',
      'Call with Arjun at 3',
    ]);
    expect(lines({work.id, clients.id, acme.id}), [
      'Personal 0 empty',
      'Work 2 open',
      'Clients 2 open',
      'Acme 1 open',
      'Acme kickoff at 4',
      'Call with Arjun at 3',
    ]);
  });

  test('the Folders tab and its open folders are kept for the next launch', () {
    final store = MemoryStore();
    LayoutPrefs(store)
      ..load()
      ..foldersShown = true
      ..setFolderOpen('a', true)
      ..setFolderOpen('b', true)
      ..setFolderOpen('a', false);

    final next = LayoutPrefs(store)..load();
    expect(next.foldersShown, isTrue);
    expect(next.openFolders, {'b'});
  });

  group('beside the rail', () {
    Future<void> pumpWindow(
      WidgetTester tester, {
      bool drawings = false,
      bool days = false,
    }) => pumpForGolden(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.dark,
      withNote: false,
      withDrawings: drawings,
      withDays: days,
    );

    Future<void> tapKey(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    Future<void> rightClick(WidgetTester tester, Finder finder) async {
      await tester.tapAt(
        tester.getCenter(finder),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }

    Future<void> submit(WidgetTester tester, String name) async {
      await tester.enterText(
        find.byKey(const ValueKey('folder-name-field')),
        name,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    Finder inTab(Finder finder) => find.descendant(
      of: find.byKey(const ValueKey('folders-tab')),
      matching: finder,
    );

    Finder rowOf(String noteId) => find.byWidgetPredicate(
      (widget) => widget is NoteRow && widget.note.id == noteId,
    );

    List<String> names(String? parentId) => [
      for (final folder in goldenFolders.tree.childrenOf(parentId)) folder.name,
    ];

    Finder page() => find.byType(FolderPage);

    Finder onPage(Finder finder) =>
        find.descendant(of: page(), matching: finder);

    String pageTitle(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('folder-page-title')))
        .data!;

    Finder tabRow() => find.byType(NoteTabRow);

    List<String> tabTitles(WidgetTester tester) => [
      for (final tab in tester.widget<NoteTabRow>(tabRow()).tabs) tab.title,
    ];

    Future<void> press(WidgetTester tester, ShortcutAction action) =>
        pressShortcut(tester, ShortcutPrefs.defaultFor(action)!);

    /// ⌘-click on a Mac, and Ctrl-click on the Linux and Windows hosts.
    Future<void> commandClick(WidgetTester tester, Finder finder) async {
      final key = AppPlatform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(key);
      await tester.tap(finder);
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('the tab and what it offers say notebook: the switch, New '
        "notebook, a row's New notebook inside and Delete notebook…, and a "
        "note's Move to notebook…, with the notebook icon", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final note = goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      Finder within(String key, Finder finder) =>
          find.descendant(of: find.byKey(ValueKey(key)), matching: finder);
      final folderWord = find.textContaining(
        RegExp('folder', caseSensitive: false),
      );

      for (final icon in [
        KapyIcons.folderOutlined,
        KapyIcons.folderAddOutlined,
        KapyIcons.folderMoveOutlined,
      ]) {
        expect(icon.paths, same(HugeIcons.strokeRoundedNotebook01));
      }
      expect(
        within('notes-switch-folders', find.text('Notebooks')),
        findsOneWidget,
      );
      expect(
        within('notes-switch-folders', findKapyIcon(KapyIcons.folderOutlined)),
        findsOneWidget,
      );

      await rightClick(tester, rowOf(note.id));
      expect(
        within('folder-note-${note.id}', find.text('Move to notebook…')),
        findsOneWidget,
      );
      expect(folderWord, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tapKey(tester, 'notes-switch-folders');
      expect(within('folders-new', find.text('New notebook')), findsOneWidget);
      expect(
        within('folders-new', findKapyIcon(KapyIcons.folderAddOutlined)),
        findsOneWidget,
      );
      await rightClick(tester, find.byKey(ValueKey('folder-${work.id}')));
      expect(
        within('new-folder-${work.id}', find.text('New notebook inside')),
        findsOneWidget,
      );
      expect(
        within('delete-folder-${work.id}', find.text('Delete notebook…')),
        findsOneWidget,
      );
      expect(folderWord, findsNothing);
    });

    testWidgets('the switch at the foot puts the folder tree in place of the '
        'notes and their filter, and the notes come back as they were', (
      tester,
    ) async {
      await pumpWindow(tester);
      goldenFolders.create('Work');
      goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notes-view')), findsOneWidget);

      await tapKey(tester, 'notes-switch-folders');
      expect(goldenPrefs.foldersShown, isTrue);
      expect(find.byKey(const ValueKey('notes-view')), findsNothing);
      expect(inTab(find.text('Work')), findsOneWidget);
      // Beside the rail, the notes in no folder are in the notes list and in
      // a folder's Add notes, not under the tree.
      expect(find.text('Not in a notebook'), findsNothing);
      expect(inTab(find.text('Dentist')), findsNothing);

      await tapKey(tester, 'notes-switch-notes');
      expect(goldenPrefs.foldersShown, isFalse);
      expect(find.byKey(const ValueKey('folders-tab')), findsNothing);
      expect(find.byKey(const ValueKey('notes-view')), findsOneWidget);
    });

    testWidgets('Drawings and Archive hold no folders, so they have no '
        'switch, and the tree is back when the notes are', (tester) async {
      await pumpWindow(tester, drawings: true);
      goldenFolders.create('Work');
      goldenNotes.archive(goldenNotes.create(body: 'Old receipts').id);
      goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notes');
      await tapKey(tester, 'notes-switch-folders');

      await tapKey(tester, 'rail-drawings');
      expect(find.byKey(const ValueKey('notes-folders-switch')), findsNothing);
      expect(find.byKey(const ValueKey('folders-tab')), findsNothing);
      await tapKey(tester, 'rail-notes');
      expect(find.byKey(const ValueKey('folders-tab')), findsOneWidget);

      await tapKey(tester, 'notes-switch-notes');
      await tapKey(tester, 'notes-view');
      await tapKey(tester, 'notes-filter-archive');
      expect(find.byKey(const ValueKey('notes-folders-switch')), findsNothing);
    });

    testWidgets('a folder opens and closes in the tree from its chevron, and '
        'opens as it was left', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final note = goldenNotes.create(body: 'Pricing ideas');
      goldenFolders.file([note.id], work.id);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      final row = find.byKey(ValueKey('folder-${work.id}'));
      expect(
        find.descendant(of: row, matching: find.text('1')),
        findsOneWidget,
      );
      expect(inTab(find.text('Pricing ideas')), findsNothing);

      await tapKey(tester, 'folder-chevron-${work.id}');
      expect(inTab(find.text('Pricing ideas')), findsOneWidget);
      expect(goldenPrefs.openFolders, {work.id});
      expect(page(), findsNothing);

      await tapKey(tester, 'folder-chevron-${work.id}');
      expect(inTab(find.text('Pricing ideas')), findsNothing);
      expect(goldenPrefs.openFolders, isEmpty);
    });

    // KAP-893: the tree names a note as the list does, so one left titled
    // New Note is called by its first line of words.
    testWidgets('a note left titled New Note is named by its first line in '
        'the tree, as the list does', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final untitled = goldenNotes.create(
        body: '${Note.untitled}\nGroceries for Sunday',
      );
      final titled = goldenNotes.create(body: 'Pricing ideas\nTiers');
      goldenFolders.file([untitled.id, titled.id], work.id);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-chevron-${work.id}');

      expect(inTab(find.text('Groceries for Sunday')), findsOneWidget);
      expect(
        inTab(find.textContaining(Note.untitled, findRichText: true)),
        findsNothing,
      );
      expect(
        inTab(find.text('Pricing ideas', findRichText: true)),
        findsOneWidget,
      );
      expect(
        inTab(find.textContaining('Tiers', findRichText: true)),
        findsNothing,
        reason: 'a title of its own names the note alone',
      );
    });

    testWidgets('a click on a folder opens it in a tab and in the tree; its '
        'page has its folders as cards and its notes at any depth, and its '
        'cards open folders in new tabs after it, and Back moves between '
        'them', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final acme = goldenFolders.create('Acme', parentId: clients.id)!;
      final roadmap = goldenNotes.create(body: 'Roadmap');
      final call = goldenNotes.create(body: 'Call with Arjun');
      final kickoff = goldenNotes.create(body: 'Acme kickoff');
      final receipts = goldenNotes.create(body: 'Old receipts');
      final dentist = goldenNotes.create(body: 'Dentist');
      goldenFolders
        ..file([roadmap.id, receipts.id], work.id)
        ..file([call.id], clients.id)
        ..file([kickoff.id], acme.id);
      goldenNotes.archive(receipts.id);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');

      await tapKey(tester, 'folder-${work.id}');
      expect(pageTitle(tester), 'Work');
      expect(goldenPrefs.openFolders, {work.id});
      expect(
        onPage(find.text('3 notes and 1 notebook, in My notes')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(ValueKey('folder-card-${clients.id}')),
          matching: find.text('2 notes'),
        ),
        findsOneWidget,
      );
      for (final note in [roadmap, call, kickoff]) {
        expect(onPage(rowOf(note.id)), findsOneWidget);
      }
      expect(onPage(rowOf(dentist.id)), findsNothing);
      expect(onPage(rowOf(receipts.id)), findsNothing);
      final name = tester.widget<Text>(
        find.descendant(
          of: find.byKey(ValueKey('folder-${work.id}')),
          matching: find.text('Work'),
        ),
      );
      expect(name.style!.fontWeight, FontWeight.w400);

      await tapKey(tester, 'folder-card-${clients.id}');
      expect(pageTitle(tester), 'Clients');
      expect(
        onPage(find.text('2 notes and 1 notebook, in Work')),
        findsOneWidget,
      );
      expect(tabTitles(tester), ['Work', 'Clients']);

      await press(tester, ShortcutAction.goBack);
      expect(pageTitle(tester), 'Work');
      expect(tabTitles(tester), ['Work', 'Clients']);

      await tester.tap(onPage(rowOf(roadmap.id)));
      await tester.pumpAndSettle();
      expect(page(), findsNothing);
      expect(openNoteBody(tester), 'Roadmap');
      expect(tabTitles(tester), ['Work', 'Roadmap', 'Clients']);

      await press(tester, ShortcutAction.goBack);
      expect(pageTitle(tester), 'Work');
    });

    testWidgets("grouped by day, a folder's page and the list's count leave "
        'out a note for a later day until its day, and grouped by tag or A to '
        'Z count it; the tree lists and counts it all along', (tester) async {
      await pumpWindow(tester, days: true);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final acme = goldenFolders.create('Acme', parentId: clients.id)!;
      final call = goldenNotes.create(body: 'Call with Arjun');
      final renewal = goldenNotes.create(body: 'Renewal notes');
      goldenFolders.file([call.id, renewal.id], acme.id);
      await tester.pumpAndSettle();
      int listCount() =>
          tester.widget<SidebarWindowBar>(find.byType(SidebarWindowBar)).count;
      final all = listCount();
      final now = goldenNotes.now();
      goldenDays.setDay(renewal.id, DateTime(now.year, now.month, now.day + 2));
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');
      await tapKey(tester, 'folder-card-${clients.id}');
      expect(pageTitle(tester), 'Clients');

      void counts({required bool listed}) {
        expect(
          onPage(
            find.text(
              listed
                  ? '2 notes and 1 notebook, in Work'
                  : '1 note and 1 notebook, in Work',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(ValueKey('folder-card-${acme.id}')),
            matching: find.text(listed ? '2 notes' : '1 note'),
          ),
          findsOneWidget,
        );
        expect(onPage(rowOf(call.id)), findsOneWidget);
        expect(
          onPage(rowOf(renewal.id)),
          listed ? findsOneWidget : findsNothing,
        );
        expect(listCount(), listed ? all : all - 1);
      }

      counts(listed: false);
      goldenPrefs
        ..setFolderOpen(clients.id, true)
        ..setFolderOpen(acme.id, true);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(ValueKey('folder-${acme.id}')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(inTab(find.text('Renewal notes')), findsOneWidget);

      for (final grouping in [NotesGrouping.byTag, NotesGrouping.aToZ]) {
        goldenPrefs.notesGrouping = grouping;
        await tester.pumpAndSettle();
        counts(listed: true);
      }
      goldenPrefs.notesGrouping = NotesGrouping.byDate;
      await tester.pumpAndSettle();
      counts(listed: false);

      goldenDays.setDay(renewal.id, DateTime(now.year, now.month, now.day));
      await tester.pumpAndSettle();
      counts(listed: true);
    });

    testWidgets("grouped by tag, a folder's page heads its notes with their "
        'first tags, as the list beside the rail does', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final call = goldenNotes.create(body: 'Call with Arjun');
      final roadmap = goldenNotes.create(body: 'Roadmap');
      goldenFolders.file([call.id, roadmap.id], work.id);
      goldenTags.addTag(call.id, goldenTags.create('Acme')!.id);
      goldenPrefs.notesGrouping = NotesGrouping.byTag;
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');

      Finder group(String label) =>
          onPage(find.byKey(ValueKey('folder-group-$label')));
      expect(group('Acme'), findsOneWidget);
      expect(group('No tag'), findsOneWidget);
      expect(
        tester.getRect(onPage(rowOf(call.id))).top,
        lessThan(tester.getRect(group('No tag')).top),
      );
      expect(
        tester.getRect(onPage(rowOf(roadmap.id))).top,
        greaterThan(tester.getRect(group('No tag')).top),
      );
    });

    testWidgets('a folder whose only note waits for a later day holds no '
        'notes on its page and its card, and never says it is empty', (
      tester,
    ) async {
      await pumpWindow(tester, days: true);
      final work = goldenFolders.create('Work')!;
      final renewals = goldenFolders.create('Renewals', parentId: work.id)!;
      final renewal = goldenNotes.create(body: 'Renewal notes');
      goldenFolders.file([renewal.id], renewals.id);
      final now = goldenNotes.now();
      goldenDays.setDay(renewal.id, DateTime(now.year, now.month, now.day + 2));
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');

      await tapKey(tester, 'folder-${work.id}');
      expect(onPage(find.text('1 notebook, in My notes')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('folder-card-${renewals.id}')),
          matching: find.text('1 note'),
        ),
        findsNothing,
      );

      await tapKey(tester, 'folder-card-${renewals.id}');
      expect(onPage(find.text('No notes, in Work')), findsOneWidget);
      expect(
        onPage(find.byKey(const ValueKey('folder-page-empty'))),
        findsNothing,
      );
      expect(onPage(rowOf(renewal.id)), findsNothing);
    });

    testWidgets('⌘-click or a middle click on a folder opens it in a tab '
        'behind, right after the one in front, once, under its icon and '
        'name', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final personal = goldenFolders.create('Personal')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      await tester.tap(rowOf(dentist.id));
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');

      await commandClick(tester, find.byKey(ValueKey('folder-${work.id}')));
      expect(tabTitles(tester), ['Dentist', 'Work']);
      expect(
        tester.widget<NoteTabRow>(tabRow()).tabs.last.icon,
        KapyIcons.folderOutlined,
      );
      expect(page(), findsNothing);
      expect(openNoteBody(tester), 'Dentist');

      await tester.tapAt(
        tester.getCenter(find.byKey(ValueKey('folder-${personal.id}'))),
        buttons: kMiddleMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await commandClick(tester, find.byKey(ValueKey('folder-${work.id}')));
      expect(tabTitles(tester), ['Dentist', 'Personal', 'Work']);

      goldenFolders.rename(work.id, 'Office');
      await tester.pumpAndSettle();
      expect(tabTitles(tester), ['Dentist', 'Personal', 'Office']);

      await tester.tap(
        find.descendant(of: tabRow(), matching: find.text('Office')),
      );
      await tester.pumpAndSettle();
      expect(pageTitle(tester), 'Office');
      expect(
        onPage(find.text('Nothing in this notebook yet.')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('folder-page-holds')), findsNothing);
    });

    testWidgets('a filed note has its folders in a light line 8 above its '
        'title, which open in this tab or behind; an unfiled note has none', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final call = goldenNotes.create(body: 'Call with Arjun\nAgenda');
      goldenNotes.create(body: 'Dentist');
      goldenFolders.file([call.id], clients.id);
      await tester.pumpAndSettle();
      final line = find.byKey(const ValueKey('note-path'));
      Finder onLine(String text) =>
          find.descendant(of: line, matching: find.text(text));

      await tester.tap(find.text('Dentist').first);
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'Dentist');
      expect(line, findsNothing);
      expect(find.byKey(const ValueKey('page-path')), findsNothing);

      await tester.tap(find.text('Call with Arjun').first);
      await tester.pumpAndSettle();
      expect(onLine('Work'), findsOneWidget);
      expect(onLine('Clients'), findsOneWidget);
      expect(onLine('My notes'), findsNothing);
      expect(onLine('Call with Arjun'), findsNothing);
      expect(find.byKey(const ValueKey('page-path')), findsNothing);
      for (final name in ['Work', 'Clients']) {
        final style = tester.widget<Text>(onLine(name)).style!;
        expect(style.fontSize, 12, reason: name);
        expect(style.height, 14 / 12, reason: name);
        expect(style.fontWeight, FontWeight.w400, reason: name);
        expect(style.color, KapyTheme.darkPalette.textSecondary, reason: name);
      }
      // Path 16, 8, the title's 38, 10, then the meta row, all in one
      // column.
      final path = tester.getRect(line);
      final meta = tester.getRect(find.byType(NoteMetaRow));
      expect(path.height, EditorMetrics.pathRow);
      expect(path.left, meta.left);
      expect(
        meta.top - path.bottom,
        EditorMetrics.pathGap + EditorMetrics.titleRow + EditorMetrics.metaGap,
      );

      await tester.tap(onLine('Work'));
      await tester.pumpAndSettle();
      expect(pageTitle(tester), 'Work');
      await press(tester, ShortcutAction.goBack);
      expect(openNoteBody(tester), 'Call with Arjun\nAgenda');

      await commandClick(tester, onLine('Clients'));
      expect(tabTitles(tester), [
        'Dentist',
        'Call with Arjun',
        'Clients',
        'Work',
      ]);
      expect(page(), findsNothing);
      expect(openNoteBody(tester), 'Call with Arjun\nAgenda');

      await tester.tapAt(
        tester.getCenter(onLine('Work')),
        buttons: kMiddleMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tabTitles(tester), [
        'Dentist',
        'Call with Arjun',
        'Clients',
        'Work',
      ]);
      expect(openNoteBody(tester), 'Call with Arjun\nAgenda');
    });

    testWidgets('a deep path folds its middle into "…", whose menu opens the '
        'folder picked, and hovering shows it whole', (tester) async {
      await pumpWindow(tester);
      String? parent;
      final ids = <String, String>{};
      for (final name in ['Work', 'Clients', 'Acme', '2026']) {
        final folder = goldenFolders.create(name, parentId: parent)!;
        ids[name] = parent = folder.id;
      }
      final kickoff = goldenNotes.create(body: 'Acme kickoff');
      goldenFolders.file([kickoff.id], parent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Acme kickoff').first);
      await tester.pumpAndSettle();
      final line = find.byKey(const ValueKey('note-path'));
      Finder onLine(String text) =>
          find.descendant(of: line, matching: find.text(text));

      for (final name in ['Work', 'Acme', '2026']) {
        expect(onLine(name), findsOneWidget, reason: name);
      }
      expect(onLine('Clients'), findsNothing);
      expect(
        find.descendant(
          of: find.byTooltip('Work › Clients › Acme › 2026'),
          matching: line,
        ),
        findsOneWidget,
      );

      await tapKey(tester, 'note-path-fold');
      await tapKey(tester, 'note-path-${ids['Clients']}');
      expect(pageTitle(tester), 'Clients');
    });

    testWidgets("a drawing's page has no days, so its path stays at the bar's "
        'top left', (tester) async {
      await pumpWindow(tester, drawings: true);
      await tapKey(tester, 'rail-drawings');
      await tester.tap(find.text('Garden plan').first);
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('page-toolbar'));
      final path = find.byKey(const ValueKey('page-path'));
      for (final name in ['Drawings', 'Garden plan']) {
        expect(
          find.descendant(of: path, matching: find.text(name)),
          findsOneWidget,
          reason: name,
        );
      }
      expect(
        tester.getTopLeft(path).dx,
        tester.getRect(bar).left + PageToolbar.inset,
      );
      expect(find.byType(DayNavigator), findsNothing);
      expect(find.byKey(const ValueKey('note-path')), findsNothing);
    });

    testWidgets('a folder in front has its date, then its actions with More '
        "last, at the row's far end", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');
      expect(page(), findsOneWidget);
      final bar = tester.getRect(find.byKey(const ValueKey('page-toolbar')));
      final date = tester.getRect(find.byType(DayNavigator));
      final actions = tester.getRect(
        find.byKey(const ValueKey('page-actions')),
      );
      expect(find.byKey(const ValueKey('page-saved')), findsNothing);
      expect(actions.right, bar.right - PageToolbar.inset);
      expect(actions.left - date.right, 8);
      final more = tester.getRect(find.byKey(const ValueKey('page-more')));
      expect(more.right, lessThan(actions.right));
      expect(more.center.dy, bar.center.dy);
      expect(date.center.dy, bar.center.dy);
    });

    testWidgets('in the list view with previews on a filed note says where it '
        'is ahead of its summary, and a note in no folder only has its '
        'summary', (tester) async {
      await pumpWindow(tester);
      goldenPrefs.notesPreviews = true;
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final call = goldenNotes.create(
        body: 'Call with Arjun\nPricing page by Friday',
      );
      final dentist = goldenNotes.create(
        body: 'Dentist\nBring the insurance card',
      );
      goldenFolders.file([call.id], clients.id);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: rowOf(call.id),
          matching: find.text('Work › Clients · Pricing page by Friday'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: rowOf(dentist.id),
          matching: find.text('Bring the insurance card'),
        ),
        findsOneWidget,
      );

      goldenFolders.file([call.id], null);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: rowOf(call.id),
          matching: find.text('Pricing page by Friday'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('⌘K opens a folder in a tab, from Archive too', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenNotes.archive(goldenNotes.create(body: 'Old receipts').id);
      await tester.pumpAndSettle();

      await tapKey(tester, 'notes-view');
      await tapKey(tester, 'notes-filter-archive');

      await press(tester, ShortcutAction.findNotes);
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'work',
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'command-menu-row-${work.name}');
      expect(pageTitle(tester), 'Work');
    });

    testWidgets('a note made while a folder is in front goes into it and opens '
        "in a new tab beside the folder's, and a deleted folder's tab closes "
        'with the tab beside it in front', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final personal = goldenFolders.create('Personal')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');
      final before = {for (final note in goldenNotes.notes) note.id};

      await press(tester, ShortcutAction.newNote);
      final made = goldenNotes.notes.singleWhere(
        (note) => !before.contains(note.id),
      );
      expect(goldenFolders.tree.folderOf(made.id), work.id);
      expect(page(), findsNothing);
      expect(
        [for (final tab in tester.widget<NoteTabRow>(tabRow()).tabs) tab.title],
        ['Work', made.title],
      );

      await tapKey(tester, 'folder-${personal.id}');
      expect(pageTitle(tester), 'Personal');
      goldenFolders.delete(personal.id);
      await tester.pumpAndSettle();
      expect(page(), findsNothing);
      expect(tabTitles(tester), ['Work', made.title]);
    });

    testWidgets('New folder names a folder in place, says there why a name '
        "won't do, and esc leaves it", (tester) async {
      await pumpWindow(tester);
      goldenFolders.create('Work');
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');

      await tapKey(tester, 'folders-new');
      await submit(tester, 'work');
      expect(
        find.text('A notebook here already has that name'),
        findsOneWidget,
      );
      await submit(tester, 'Ideas');
      expect(names(null), ['Ideas', 'Work']);
      expect(find.byKey(const ValueKey('folder-name-field')), findsNothing);

      await tapKey(tester, 'folders-new');
      await tester.enterText(
        find.byKey(const ValueKey('folder-name-field')),
        'Later',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('folder-name-field')), findsNothing);
      expect(names(null), ['Ideas', 'Work']);
    });

    testWidgets("a folder's menu renames it, makes a folder inside it, and "
        'deletes it with an Undo that brings back what was in it', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final note = goldenNotes.create(body: 'Pricing ideas');
      goldenFolders.file([note.id], work.id);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      Future<void> choose(String action) async {
        await rightClick(tester, find.byKey(ValueKey('folder-${work.id}')));
        await tapKey(tester, '$action-folder-${work.id}');
      }

      await choose('rename');
      await submit(tester, 'Office');
      expect(names(null), ['Office']);

      await choose('new');
      expect(goldenPrefs.openFolders, {work.id});
      await submit(tester, 'Suppliers');
      expect(names(work.id), ['Clients', 'Suppliers']);

      await choose('delete');
      expect(find.text('Delete “Office”?'), findsOneWidget);
      expect(
        find.text('Its 1 note and 2 notebooks move to My notes.'),
        findsOneWidget,
      );
      expectDestructive(
        tester,
        find.byKey(const ValueKey('folder-delete-confirm')),
      );
      await tapKey(tester, 'folder-delete-confirm');
      expect(names(null), ['Clients', 'Suppliers']);
      expect(goldenFolders.tree.folderOf(note.id), isNull);
      expect(find.text('Deleted “Office”'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(names(null), ['Office']);
      expect(goldenFolders.tree.folderOf(note.id), work.id);
      expect(goldenFolders.tree.byId(clients.id)!.parentId, work.id);
    });

    testWidgets('Move to… moves a folder with what is in it, never into '
        'itself, and Undo moves it back', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final personal = goldenFolders.create('Personal')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await rightClick(tester, find.byKey(ValueKey('folder-${work.id}')));
      await tapKey(tester, 'move-folder-${work.id}');

      await tapKey(tester, 'folder-pick-${clients.id}');
      expect(find.byKey(const ValueKey('folder-picker')), findsOneWidget);
      expect(goldenFolders.tree.byId(work.id)!.parentId, isNull);

      await tapKey(tester, 'folder-pick-${personal.id}');
      expect(goldenFolders.tree.byId(work.id)!.parentId, personal.id);
      expect(find.text('Moved “Work” to “Personal”'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.byId(work.id)!.parentId, isNull);
    });

    for (final width in [1440.0, 700.0, 400.0]) {
      testWidgets('in a ${width.toInt()} wide window, Move to… opens beside '
          'its menu, level with its line, and the menu stays open under it '
          'till esc comes back to it (KAP-727)', (tester) async {
        await pumpForGolden(
          tester,
          size: Size(width, 800),
          brightness: Brightness.dark,
          withNote: false,
        );
        final work = goldenFolders.create('Work')!;
        goldenFolders.create('Personal');
        await tester.pumpAndSettle();
        final show = find.byKey(const ValueKey('page-show-list'));
        if (show.hitTestable().evaluate().isNotEmpty) {
          await tester.tap(show);
          await tester.pumpAndSettle();
        }
        await tapKey(tester, 'notes-switch-folders');
        final row = tester.getRect(find.byKey(ValueKey('folder-${work.id}')));

        Future<(Rect, Rect, Rect)> moveFrom(Offset click) async {
          await tester.tapAt(
            click,
            buttons: kSecondaryButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          final menuFinder = find.byKey(const ValueKey('kapy-context-menu'));
          final menu = tester.getRect(menuFinder);
          final line = tester.getRect(
            find.byKey(ValueKey('move-folder-${work.id}')),
          );
          await tapKey(tester, 'move-folder-${work.id}');
          final picker = find.byKey(const ValueKey('folder-picker'));
          final opened = tester.getRect(picker);
          expect(tester.getRect(menuFinder), menu, reason: 'the menu stays');
          expect(
            tester
                .widget<ColoredBox>(
                  find
                      .ancestor(
                        of: find.byKey(ValueKey('move-folder-${work.id}')),
                        matching: find.byType(ColoredBox),
                      )
                      .first,
                )
                .color,
            isNot(Colors.transparent),
            reason: 'its line stays lit while its list is open',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(picker, findsNothing);
          expect(menuFinder, findsOneWidget, reason: 'esc comes back to it');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(menuFinder, findsNothing);
          return (menu, line, opened);
        }

        // Clear of the rail, which stands in the inset pane.
        final window = Rect.fromLTRB(
          WindowPane.inset + SpacesRail.width + 8,
          8,
          width - 8,
          792,
        );
        for (final click in [
          row.centerLeft + const Offset(16, 0),
          row.centerRight - const Offset(16, 0),
        ]) {
          final (menu, line, opened) = await moveFrom(click);
          expect(
            opened.top,
            line.top - PopoverAtSpot.besideInset,
            reason: 'its first row level with Move to…',
          );
          expect(window.intersect(opened), opened, reason: 'in the window');
          final right = menu.right + 4 + opened.width <= window.right;
          final left = menu.left - 4 - opened.width >= window.left;
          final grewRight = click.dx < menu.center.dx;
          if (right && (grewRight || !left)) {
            expect(opened.left, menu.right + 4, reason: 'to its right');
          } else if (left) {
            expect(opened.right, menu.left - 4, reason: 'flipped left');
          } else {
            final roomier =
                window.right - menu.right >= menu.left - window.left;
            expect(
              roomier ? opened.right : opened.left,
              roomier ? window.right : window.left,
              reason: 'at the edge of the roomier side',
            );
          }
          expect(
            math.max(opened.left - menu.left, menu.right - opened.right),
            greaterThanOrEqualTo(PopoverAtSpot.besidePeek),
            reason:
                "some of the menu shows, as it is never in the menu's place",
          );
        }
      }, variant: TargetPlatformVariant.desktop());
    }

    testWidgets('Move to folder… files a note, in a new folder named in its '
        'field, and Undo takes it back out', (tester) async {
      await pumpWindow(tester);
      goldenFolders.create('Work');
      final note = goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      await rightClick(tester, rowOf(note.id));
      await tapKey(tester, 'folder-note-${note.id}');

      await tester.enterText(
        find.byKey(const ValueKey('folder-picker-field')),
        'Ideas',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('folder-pick-top')), findsNothing);
      expect(find.text('New notebook “Ideas”'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(names(null), ['Ideas', 'Work']);
      final ideas = goldenFolders.tree.top.first;
      expect(goldenFolders.tree.folderOf(note.id), ideas.id);
      expect(find.text('Moved to “Ideas”'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(note.id), isNull);
    });

    /// Where the menu a right click at [click] opens sits, its Move to
    /// folder… line, and where the folder list that line opens sits. The
    /// menu stays open under the list, esc comes back to it, and esc again
    /// closes it.
    Future<(Rect, Rect, Rect)> moveFrom(
      WidgetTester tester,
      String noteId,
      Offset click,
    ) async {
      await tester.tapAt(
        click,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final menuFinder = find.byKey(const ValueKey('kapy-context-menu'));
      final menu = tester.getRect(menuFinder);
      final line = tester.getRect(find.byKey(ValueKey('folder-note-$noteId')));
      await tapKey(tester, 'folder-note-$noteId');
      final picker = find.byKey(const ValueKey('folder-picker'));
      final opened = tester.getRect(picker);
      expect(tester.getRect(menuFinder), menu, reason: 'the menu stays');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(menuFinder, findsOneWidget, reason: 'esc comes back to it');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menuFinder, findsNothing);
      return (menu, line, opened);
    }

    /// The menu opens off the row, below it or above it, so the click is on
    /// no item, and the list opens beside the menu with its first row level
    /// with [line], as a submenu does. Where [window] has no room for both
    /// side by side, it keeps some of the menu showing.
    void expectBeside(
      Rect menu,
      Rect line,
      Rect opened,
      Offset click, {
      required Rect window,
    }) {
      expect(menu.contains(click), isFalse, reason: '$menu covers $click');
      expect(window.intersect(opened), opened, reason: 'in the window');
      expect(opened.top, line.top - PopoverAtSpot.besideInset);
      final fits =
          menu.right + 4 + opened.width <= window.right ||
          menu.left - 4 - opened.width >= window.left;
      if (fits) {
        expect(
          opened.left == menu.right + 4 || opened.right == menu.left - 4,
          isTrue,
          reason: '$opened beside $menu',
        );
      } else {
        expect(
          math.max(opened.left - menu.left, menu.right - opened.right),
          greaterThanOrEqualTo(PopoverAtSpot.besidePeek),
          reason: '$opened leaves some of $menu showing',
        );
      }
    }

    testWidgets('Move to folder… opens beside its menu, level with its line, '
        'as a submenu does, and the menu stays open under it', (tester) async {
      await pumpWindow(tester);
      goldenFolders.create('Work');
      final note = goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      final row = tester.getRect(rowOf(note.id));

      const window = Rect.fromLTRB(8, 8, 1432, 892);
      for (final click in [
        row.centerRight - const Offset(16, 0),
        row.centerLeft + const Offset(16, 0),
      ]) {
        final (menu, line, opened) = await moveFrom(tester, note.id, click);
        expectBeside(menu, line, opened, click, window: window);
      }

      // More keeps to the window's right edge, so its list opens on its left.
      await tester.tap(rowOf(note.id));
      await tester.pumpAndSettle();
      await tapKey(tester, 'page-more');
      final more = tester.getRect(
        find.byKey(const ValueKey('kapy-context-menu')),
      );
      final line = tester.getRect(
        find.byKey(const ValueKey('page-more-folder')),
      );
      await tapKey(tester, 'page-more-folder');
      final opened = tester.getRect(
        find.byKey(const ValueKey('folder-picker')),
      );
      expect(opened.right, more.left - 4);
      expect(opened.top, line.top - PopoverAtSpot.besideInset);
      expect(
        tester.getRect(find.byKey(const ValueKey('kapy-context-menu'))),
        more,
      );
    });

    testWidgets('in a 400 wide window, Move to folder… opens over part of '
        'its menu, keeps 8 inside the window, and its list shortens when the '
        'window is short', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(400, 800),
        brightness: Brightness.dark,
        withNote: false,
      );
      final note = goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      await tapKey(tester, 'page-show-list');
      final row = tester.getRect(rowOf(note.id));
      const window = Rect.fromLTRB(8, 8, 392, 792);

      for (final click in [
        row.centerRight - const Offset(8, 0),
        row.centerLeft + const Offset(8, 0),
      ]) {
        final (menu, line, opened) = await moveFrom(tester, note.id, click);
        expectBeside(menu, line, opened, click, window: window);
      }

      for (var i = 1; i <= 12; i++) {
        goldenFolders.create('Folder $i');
      }
      tester.view.physicalSize = const Size(400, 300);
      await tester.pumpAndSettle();
      final (_, _, short) = await moveFrom(
        tester,
        note.id,
        tester.getRect(rowOf(note.id)).centerRight - const Offset(8, 0),
      );
      expect(const Rect.fromLTRB(8, 8, 392, 292).intersect(short), short);
    });

    testWidgets("in a 300 tall window, the tag list from a note's menu "
        'shortens to fit', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(400, 800),
        brightness: Brightness.dark,
        withNote: false,
      );
      for (var i = 1; i <= 12; i++) {
        goldenTags.create('Tag $i');
      }
      final note = goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      await tapKey(tester, 'page-show-list');
      tester.view.physicalSize = const Size(400, 300);
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getRect(rowOf(note.id)).centerRight - const Offset(8, 0),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'tags-note-${note.id}');
      expect(find.byKey(const ValueKey('tag-picker-field')), findsOneWidget);
    });

    testWidgets(
      "a note's menu, opened mid-list in a short window, stays inside "
      'it with no item under the pointer',
      (tester) async {
        await pumpWindow(tester);
        final notes = [
          for (var i = 1; i <= 3; i++) goldenNotes.create(body: 'Note $i'),
        ];
        tester.view.physicalSize = const Size(1440, 360);
        await tester.pumpAndSettle();
        final rows = [for (final note in notes) tester.getRect(rowOf(note.id))]
          ..sort((a, b) => a.top.compareTo(b.top));
        final at = rows[1].centerRight - const Offset(16, 0);
        await tester.tapAt(
          at,
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        final menu = tester.getRect(
          find.byKey(const ValueKey('kapy-context-menu')),
        );
        expect(const Rect.fromLTWH(0, 0, 1440, 360).intersect(menu), menu);
        expect(
          !menu.contains(at) || at.dy == menu.top || at.dy == menu.bottom,
          isTrue,
          reason: '$menu holds the pointer at $at',
        );
        final underPointer = {
          for (final entry in tester.hitTestOnBinding(at).path) entry.target,
        };
        expect(
          find
              .byType(PopupMenuItem<String>)
              .evaluate()
              .where((item) => underPointer.contains(item.renderObject)),
          isEmpty,
        );
      },
    );

    testWidgets('Move to folder… works from the keyboard: ↓ in More reaches '
        'it, ↵ opens the list beside the menu with its field ready, ↓ there '
        'keeps the folder it reaches in sight, and ↵ closes both', (
      tester,
    ) async {
      await pumpWindow(tester);
      final folders = [
        for (var i = 1; i <= 14; i++)
          goldenFolders.create('Folder ${i.toString().padLeft(2, '0')}')!,
      ];
      final note = goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      await tester.tap(rowOf(note.id));
      await tester.pumpAndSettle();
      await tapKey(tester, 'page-more');
      final menu = tester.getRect(
        find.byKey(const ValueKey('kapy-context-menu')),
      );

      final item = find.byKey(const ValueKey('page-more-folder'));
      FocusNode itemFocus() => Focus.of(
        tester.element(
          find.descendant(of: item, matching: find.byType(KapyMenuActionRow)),
        ),
      );
      for (var i = 0; i < 20 && !itemFocus().hasPrimaryFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(itemFocus().hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final picker = find.byKey(const ValueKey('folder-picker'));
      expect(tester.getRect(picker).right, menu.left - 4);
      final field = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('folder-picker-field')),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.focusNode.hasPrimaryFocus, isTrue);

      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      final list = tester.getRect(
        find.descendant(of: picker, matching: find.byType(ListView)),
      );
      final reached = tester.getRect(
        find.byKey(ValueKey('folder-pick-${folders[11].id}')),
      );
      expect(reached.top, greaterThanOrEqualTo(list.top));
      expect(reached.bottom, lessThanOrEqualTo(list.bottom));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(note.id), folders[11].id);
      expect(picker, findsNothing);
      expect(find.byKey(const ValueKey('kapy-context-menu')), findsNothing);
    });

    testWidgets("a drawing can't be filed, so its menu has no Move to "
        'folder…', (tester) async {
      await pumpWindow(tester, drawings: true);
      await tapKey(tester, 'rail-drawings');
      final drawing = goldenNotes.notes.firstWhere((note) => note.isDrawing);
      await rightClick(tester, rowOf(drawing.id));
      expect(find.byKey(ValueKey('pin-note-${drawing.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('folder-note-${drawing.id}')), findsNothing);
    });

    /// The hint beside the menu line under [item].
    String? hintOf(WidgetTester tester, Finder item) => tester
        .widget<KapyMenuActionRow>(
          find.descendant(of: item, matching: find.byType(KapyMenuActionRow)),
        )
        .action
        .hint;

    testWidgets('Move to folder… files the open note from ⌘K and from the '
        "page's More too, with no shortcut beside it", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final personal = goldenFolders.create('Personal')!;
      final note = goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      await tester.tap(rowOf(note.id));
      await tester.pumpAndSettle();

      await press(tester, ShortcutAction.findNotes);
      await tester.enterText(
        find.byKey(const ValueKey('command-menu-field')),
        'move',
      );
      await tester.pumpAndSettle();
      expect(find.text('Actions'), findsOneWidget);
      await tapKey(tester, 'command-menu-row-Move to notebook…');
      await tapKey(tester, 'folder-pick-${work.id}');
      expect(goldenFolders.tree.folderOf(note.id), work.id);

      await tapKey(tester, 'page-more');
      final more = find.byKey(const ValueKey('page-more-folder'));
      expect(hintOf(tester, more), isNull);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tapKey(tester, 'folder-pick-${personal.id}');
      expect(goldenFolders.tree.folderOf(note.id), personal.id);

      await rightClick(tester, rowOf(note.id));
      expect(
        hintOf(tester, find.byKey(ValueKey('folder-note-${note.id}'))),
        isNull,
      );
    });

    testWidgets('picked notes take a tag together from their menu and move '
        'together from their bar, and Undo puts each back in its own folder', (
      tester,
    ) async {
      await pumpWindow(tester);
      goldenPrefs.sidebarWidth = LayoutPrefs.maxSidebarWidth;
      final work = goldenFolders.create('Work')!;
      final personal = goldenFolders.create('Personal')!;
      final filed = goldenNotes.create(body: 'Pricing ideas');
      final loose = goldenNotes.create(body: 'Dentist');
      goldenFolders.file([filed.id], work.id);
      final money = goldenTags.create('Money')!;
      goldenTags.addTag(filed.id, money.id);
      await tester.pumpAndSettle();
      await tester.tap(rowOf(filed.id));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(rowOf(loose.id));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      await rightClick(tester, rowOf(loose.id));
      expect(find.text('2 notes'), findsOneWidget);
      final folderItem = find.byKey(ValueKey('picked-folder-note-${loose.id}'));
      expect(hintOf(tester, folderItem), isNull);
      await tapKey(tester, 'picked-tags-note-${loose.id}');
      final row = find.byKey(ValueKey('tag-row-${money.id}'));
      expect(
        find.descendant(of: row, matching: find.byType(KapyIcon)),
        findsOneWidget,
      );
      expect(
        tester
            .widget<KapyIcon>(
              find.descendant(of: row, matching: find.byType(KapyIcon)),
            )
            .icon,
        KapyIcons.removeRounded,
        reason: 'only one of the two carries it, so it is dashed',
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      for (final note in [filed, loose]) {
        expect(goldenTags.tagsOf(note.id).map((tag) => tag.id), [money.id]);
      }
      await tester.tap(row);
      await tester.pumpAndSettle();
      for (final note in [filed, loose]) {
        expect(goldenTags.tagsOf(note.id), isEmpty);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(row, findsNothing);
      expect(
        find.text('2 notes'),
        findsOneWidget,
        reason: 'esc in the tag list comes back to the menu',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tapKey(tester, 'picked-folder');
      await tapKey(tester, 'folder-pick-${personal.id}');
      for (final note in [filed, loose]) {
        expect(goldenFolders.tree.folderOf(note.id), personal.id);
      }
      expect(find.text('Moved 2 notes to “Personal”'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(filed.id), work.id);
      expect(goldenFolders.tree.folderOf(loose.id), isNull);
    });

    testWidgets('a tag that a full note has no room for still comes off the '
        'other picked notes, and putting it back says how far it went', (
      tester,
    ) async {
      await pumpWindow(tester);
      goldenPrefs.sidebarWidth = LayoutPrefs.maxSidebarWidth;
      final money = goldenTags.create('Money')!;
      final tagged = goldenNotes.create(body: 'Pricing ideas');
      final full = goldenNotes.create(body: 'Dentist');
      goldenTags.addTag(tagged.id, money.id);
      goldenTags.setTags(full.id, [
        for (var i = 1; i <= noteTagsMax; i++) goldenTags.create('Tag $i')!.id,
      ]);
      await tester.pumpAndSettle();
      await tester.tap(rowOf(tagged.id));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(rowOf(full.id));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      await rightClick(tester, rowOf(full.id));
      await tapKey(tester, 'picked-tags-note-${full.id}');
      final row = find.byKey(ValueKey('tag-row-${money.id}'));
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(goldenTags.tagsOf(tagged.id), isEmpty);
      expect(goldenTags.tagsOf(full.id), hasLength(noteTagsMax));

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(goldenTags.tagsOf(tagged.id).map((tag) => tag.id), [money.id]);
      expect(goldenTags.tagsOf(full.id), hasLength(noteTagsMax));
      expect(
        find.text('Added to 1 of 2 notes. One already has $noteTagsMax tags.'),
        findsOneWidget,
      );
    });

    testWidgets("Undo after a move says so when a note's folder has been "
        'deleted since, and still puts back the rest', (tester) async {
      await pumpWindow(tester);
      goldenPrefs.sidebarWidth = LayoutPrefs.maxSidebarWidth;
      final work = goldenFolders.create('Work')!;
      final personal = goldenFolders.create('Personal')!;
      final filed = goldenNotes.create(body: 'Pricing ideas');
      final loose = goldenNotes.create(body: 'Dentist');
      goldenFolders.file([filed.id], work.id);
      await tester.pumpAndSettle();
      await tester.tap(rowOf(filed.id));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(rowOf(loose.id));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      await tapKey(tester, 'picked-folder');
      await tapKey(tester, 'folder-pick-${personal.id}');

      goldenFolders.delete(work.id);
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('That notebook was deleted'), findsOneWidget);
      expect(goldenFolders.tree.folderOf(filed.id), personal.id);
      expect(goldenFolders.tree.folderOf(loose.id), isNull);
    });

    for (final (choice, key) in [
      ('New notebook inside', 'new-folder'),
      ('Rename', 'rename-folder'),
    ]) {
      testWidgets('$choice from a folder row\'s menu gives its name field the '
          'keyboard (KAP-594)', (tester) async {
        await pumpWindow(tester);
        final work = goldenFolders.create('Work')!;
        await tester.pumpAndSettle();
        await tapKey(tester, 'notes-switch-folders');

        await rightClick(tester, find.byKey(ValueKey('folder-${work.id}')));
        await tapKey(tester, '$key-${work.id}');

        final field = find.descendant(
          of: find.byKey(const ValueKey('folder-name-field')),
          matching: find.byType(EditableText),
        );
        expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      }, variant: TargetPlatformVariant.desktop());
    }

    testWidgets('a name typed straight after New folder, before the field is '
        'built, lands in it and Enter keeps it (KAP-645)', (tester) async {
      await pumpWindow(tester);
      await tapKey(tester, 'notes-switch-folders');

      Future<void> typeAtOnce(String typed) async {
        for (final character in typed.split('')) {
          final key = switch (character) {
            '\b' => LogicalKeyboardKey.backspace,
            '\n' => LogicalKeyboardKey.enter,
            _ => LogicalKeyboardKey(character.toLowerCase().codeUnitAt(0)),
          };
          final printable = character != '\b' && character != '\n';
          await tester.sendKeyDownEvent(
            key,
            character: printable ? character : null,
          );
          await tester.sendKeyUpEvent(key);
        }
      }

      final field = find.byKey(const ValueKey('folder-name-field'));
      await tester.tap(find.byKey(const ValueKey('folders-new')));
      await typeAtOnce('Clientx\bs\n');
      expect(field, findsNothing);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(names(null), ['Clients']);

      await tapKey(tester, 'folders-new');
      expect(field, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('folders-new')));
      await typeAtOnce('Ideas\n');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(names(null), ['Clients', 'Ideas']);
    }, variant: TargetPlatformVariant.desktop());

    /// Types [typed] as the desktop engine hands keys on: each goes to the
    /// app first, and one it leaves alone goes to the field the platform's
    /// text input is connected to, or nowhere while none is.
    Future<void> typeAsPlatform(WidgetTester tester, String typed) async {
      for (final character in typed.split('')) {
        final key = switch (character) {
          '\b' => LogicalKeyboardKey.backspace,
          '\n' => LogicalKeyboardKey.enter,
          _ => LogicalKeyboardKey(character.toLowerCase().codeUnitAt(0)),
        };
        final printable = character != '\b' && character != '\n';
        final handled = await tester.sendKeyDownEvent(
          key,
          character: printable ? character : null,
        );
        await tester.sendKeyUpEvent(key);
        final input = tester.testTextInput;
        if (handled || !input.hasAnyClients) continue;
        if (character == '\n') {
          await input.receiveAction(TextInputAction.done);
          continue;
        }
        final state = input.editingState ?? const {};
        final text = state['text'] as String? ?? '';
        final selection = TextSelection(
          baseOffset: state['selectionBase'] as int? ?? text.length,
          extentOffset: state['selectionExtent'] as int? ?? text.length,
        );
        final start = selection.start < 0 ? text.length : selection.start;
        final end = selection.end < 0 ? text.length : selection.end;
        final (before, after) = character == '\b' && start == end
            ? (text.substring(0, math.max(0, start - 1)), text.substring(end))
            : (text.substring(0, start), text.substring(end));
        final added = character == '\b' ? '' : character;
        final value = TextEditingValue(
          text: '$before$added$after',
          selection: TextSelection.collapsed(
            offset: before.length + added.length,
          ),
        );
        // The platform keeps its own copy, as the app only hears of it.
        input.editingState = value.toJSON();
        input.updateEditingValue(value);
      }
    }

    testWidgets('a name typed at once after New folder, ↵ and all, makes the '
        'folder and nothing else: no note from the empty page behind '
        '(KAP-761)', (tester) async {
      await pumpWindow(tester);
      await tapKey(tester, 'notes-switch-folders');
      final notesBefore = goldenNotes.notes.length;

      await tester.tap(find.byKey(const ValueKey('folders-new')));
      await typeAsPlatform(tester, 'Clients\n');
      await tester.pumpAndSettle();

      expect(names(null), ['Clients']);
      expect(goldenNotes.notes, hasLength(notesBefore));
    }, variant: TargetPlatformVariant.desktop());

    for (final (choice, key, typed, named) in [
      ('New notebook inside', 'new-folder', 'Inner\n', ['Work', 'Inner']),
      ('Rename', 'rename-folder', 'Clients\n', ['Clients']),
    ]) {
      testWidgets('a name typed at once after $choice from a folder row\'s '
          'menu goes into its field in order (KAP-761)', (tester) async {
        await pumpWindow(tester);
        final work = goldenFolders.create('Work')!;
        await tester.pumpAndSettle();
        await tapKey(tester, 'notes-switch-folders');
        await rightClick(tester, find.byKey(ValueKey('folder-${work.id}')));

        await tester.tap(find.byKey(ValueKey('$key-${work.id}')));
        await typeAsPlatform(tester, typed);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('folder-name-field')), findsNothing);
        expect([...names(null), ...names(work.id)], named);
      }, variant: TargetPlatformVariant.desktop());
    }

    testWidgets(
      'esc typed at once after New folder makes no folder and no note (KAP-761)',
      (tester) async {
        await pumpWindow(tester);
        await tapKey(tester, 'notes-switch-folders');
        final notesBefore = goldenNotes.notes.length;
        final bodies = [for (final note in goldenNotes.notes) note.body];

        await tester.tap(find.byKey(const ValueKey('folders-new')));
        await typeAsPlatform(tester, 'Wo');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(names(null), isEmpty);
        expect(find.byKey(const ValueKey('folder-name-field')), findsNothing);
        expect(goldenNotes.notes, hasLength(notesBefore));
        expect([for (final note in goldenNotes.notes) note.body], bodies);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      '↵ alone at once after New folder makes no folder and no note (KAP-761)',
      (tester) async {
        await pumpWindow(tester);
        await tapKey(tester, 'notes-switch-folders');
        final notesBefore = goldenNotes.notes.length;

        await tester.tap(find.byKey(const ValueKey('folders-new')));
        await typeAsPlatform(tester, '\n');
        await tester.pumpAndSettle();

        expect(names(null), isEmpty);
        expect(goldenNotes.notes, hasLength(notesBefore));
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'keys typed after the name and ↵ neither rename the folder nor make a note (KAP-761)',
      (tester) async {
        await pumpWindow(tester);
        await tapKey(tester, 'notes-switch-folders');
        final notesBefore = goldenNotes.notes.length;
        final bodies = [for (final note in goldenNotes.notes) note.body];

        await tester.tap(find.byKey(const ValueKey('folders-new')));
        await typeAsPlatform(tester, 'Clients\nxy');
        await tester.pumpAndSettle();

        expect(names(null), ['Clients']);
        expect(goldenNotes.notes, hasLength(notesBefore));
        expect([for (final note in goldenNotes.notes) note.body], bodies);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    for (final (choice, key) in [
      ('New notebook inside', 'new-folder'),
      ('Rename', 'rename-folder'),
    ]) {
      testWidgets(
        'esc typed at once after $choice from a folder row\'s menu closes it and changes nothing (KAP-761)',
        (tester) async {
          await pumpWindow(tester);
          final work = goldenFolders.create('Work')!;
          await tester.pumpAndSettle();
          await tapKey(tester, 'notes-switch-folders');
          await rightClick(tester, find.byKey(ValueKey('folder-${work.id}')));
          await tester.tap(find.byKey(ValueKey('$key-${work.id}')));
          await typeAsPlatform(tester, 'Zz');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('folder-name-field')), findsNothing);
          expect([...names(null), ...names(work.id)], ['Work']);
        },
        variant: TargetPlatformVariant.desktop(),
      );
    }

    for (final (choice, typed, named) in [
      ('Rename', 'Customers\n', ['Customers']),
      ('Rename, then esc', 'Cust\u001b', ['Clients']),
    ]) {
      testWidgets(
        'a name typed at once after $choice from a folder card\'s menu goes into its popover in order (KAP-761)',
        (tester) async {
          await pumpWindow(tester);
          final work = goldenFolders.create('Work')!;
          final clients = goldenFolders.create('Clients', parentId: work.id)!;
          await tester.pumpAndSettle();
          await tapKey(tester, 'notes-switch-folders');
          await tapKey(tester, 'folder-${work.id}');
          final notesBefore = goldenNotes.notes.length;
          await rightClick(
            tester,
            find.byKey(ValueKey('folder-card-${clients.id}')),
          );
          await tester.tap(find.byKey(ValueKey('rename-folder-${clients.id}')));
          final escape = typed.endsWith('\u001b');
          await typeAsPlatform(
            tester,
            escape ? typed.substring(0, typed.length - 1) : typed,
          );
          if (escape) await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('folder-name-popover')),
            findsNothing,
          );
          expect(names(work.id), named);
          expect(goldenNotes.notes, hasLength(notesBefore));
        },
        variant: TargetPlatformVariant.desktop(),
      );
    }

    // A first folder ever, named by keys that start a few milliseconds after
    // the click, some before the field is built and the rest as it gets the
    // keyboard and after, through the platform's text input (KAP-645).
    for (final (early, late) in [
      ('', 'Clients\n'),
      ('C', 'lients\n'),
      ('Cli', 'ents\n'),
      ('Clients', '\n'),
      ('Clientx\bs\n', ''),
    ]) {
      testWidgets('the first folder ever takes a name typed at once after New '
          'folder, "${early.replaceAll('\n', '↵').replaceAll('\b', '⌫')}" '
          'before its field is built and '
          '"${late.replaceAll('\n', '↵').replaceAll('\b', '⌫')}" through '
          'the text input (KAP-645)', (tester) async {
        await pumpWindow(tester);
        await tapKey(tester, 'notes-switch-folders');
        expect(names(null), isEmpty, reason: 'a fresh profile');

        await tester.tap(find.byKey(const ValueKey('folders-new')));
        await typeAsPlatform(tester, early);
        for (final character in late.split('')) {
          await tester.pump(const Duration(milliseconds: 2));
          await typeAsPlatform(tester, character);
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('folder-name-field')), findsNothing);
        expect(names(null), ['Clients']);
      }, variant: TargetPlatformVariant.desktop());
    }

    testWidgets('a name being typed inside a folder keeps what was typed, '
        'and the keyboard, when a folder above it goes, as from another '
        'device (KAP-645)', (tester) async {
      await pumpWindow(tester);
      final alpha = goldenFolders.create('Alpha')!;
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await rightClick(tester, find.byKey(ValueKey('folder-${work.id}')));
      await tapKey(tester, 'new-folder-${work.id}');
      await typeAsPlatform(tester, 'Cli');

      goldenFolders.delete(alpha.id);
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byKey(const ValueKey('folder-name-field')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(field).controller.text, 'Cli');
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);

      await typeAsPlatform(tester, 'ents\n');
      await tester.pumpAndSettle();
      expect(names(work.id), ['Clients']);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('New folder with the list scrolled away from its field leaves '
        'the keyboard alone (KAP-645)', (tester) async {
      await pumpWindow(tester);
      for (var i = 0; i < 80; i++) {
        goldenFolders.create('Folder ${i.toString().padLeft(2, '0')}');
      }
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const ValueKey('folders-tab')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();

      await tapKey(tester, 'folders-new');
      await tester.pump(const Duration(seconds: 30));
      expect(
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyH, character: 'h'),
        isFalse,
        reason: 'no field took the keyboard, so the key goes where it would',
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyH);

      list.position.jumpTo(0);
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byKey(const ValueKey('folder-name-field')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(field).controller.text, isEmpty);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('in a 400 wide window, a folder opens to its notes with the '
        "page's Add notes, which alone opens Add notes over it (KAP-646)", (
      tester,
    ) async {
      await pumpForGolden(
        tester,
        size: const Size(400, 800),
        brightness: Brightness.dark,
        withNote: false,
      );
      final work = goldenFolders.create('Work')!;
      final pricing = goldenNotes.create(body: 'Pricing ideas');
      goldenNotes.create(body: 'Dentist');
      goldenFolders.file([pricing.id], work.id);
      await tester.pumpAndSettle();
      await tapKey(tester, 'page-show-list');
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');

      final panel = find.byKey(const ValueKey('add-notes'));
      final add = find.byKey(const ValueKey('folder-page-add-notes'));
      expect(panel, findsNothing);
      expect(add.hitTestable(), findsOneWidget);
      expect(onPage(find.text('Pricing ideas')).hitTestable(), findsOneWidget);

      await tapKey(tester, 'folder-page-add-notes');
      expect(panel, findsOneWidget);
      expect(add, findsNothing);
      final pageRect = tester.getRect(page());
      expect(pageRect.intersect(tester.getRect(panel)), tester.getRect(panel));

      await tapKey(tester, 'add-notes-close');
      expect(panel, findsNothing);
      expect(add.hitTestable(), findsOneWidget);
    });

    for (final width in [560.0, 640.0, 1000.0]) {
      testWidgets('a new folder in a ${width.toInt()} wide window opens to its '
          'whole heading, with Add notes put away until asked for (KAP-726)', (
        tester,
      ) async {
        await pumpForGolden(
          tester,
          size: Size(width, 800),
          brightness: Brightness.dark,
          withNote: false,
        );
        goldenNotes.create(body: 'Pricing ideas');
        await tester.pumpAndSettle();
        final show = find.byKey(const ValueKey('page-show-list'));
        if (show.hitTestable().evaluate().isNotEmpty) {
          await tester.tap(show);
          await tester.pumpAndSettle();
        }
        await tapKey(tester, 'notes-switch-folders');
        await tapKey(tester, 'folders-new');
        await submit(tester, 'Work documents');

        expect(
          tester.getSize(page()).width,
          inInclusiveRange(412, 680),
          reason:
              'too narrow to keep Add notes beside the page, and wide '
              'enough that it used to open over the page by itself',
        );
        final panel = find.byKey(const ValueKey('add-notes'));
        final title = find.byKey(const ValueKey('folder-page-title'));
        expect(panel, findsNothing);
        expect(pageTitle(tester), 'Work documents');
        expect(
          tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
          isFalse,
          reason: 'the heading is shown whole, not cut to "Work do…"',
        );
        final end = Offset(
          tester.getTopRight(title).dx - 2,
          tester.getCenter(title).dy,
        );
        expect(
          tester
              .hitTestOnBinding(end)
              .path
              .any((entry) => entry.target == tester.renderObject(title)),
          isTrue,
          reason: 'nothing lies over the heading',
        );
        expect(
          onPage(find.text('Use Add notes, or drag notes here.')),
          findsOneWidget,
        );

        await tapKey(tester, 'folder-page-add-notes');
        expect(panel, findsOneWidget);
        await tapKey(tester, 'add-notes-close');
        expect(panel, findsNothing);
      });
    }

    testWidgets("a folder card's menu and the page's More act on that folder, "
        'naming it in a field where the menu was', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      goldenFolders.create('Suppliers', parentId: work.id);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');

      await rightClick(
        tester,
        find.byKey(ValueKey('folder-card-${clients.id}')),
      );
      expect(find.byKey(ValueKey('new-folder-${clients.id}')), findsNothing);
      await tapKey(tester, 'rename-folder-${clients.id}');
      expect(find.byKey(const ValueKey('folder-name-popover')), findsOneWidget);
      await submit(tester, 'suppliers');
      expect(
        find.text('A notebook here already has that name'),
        findsOneWidget,
      );
      await submit(tester, 'Customers');
      expect(find.byKey(const ValueKey('folder-name-popover')), findsNothing);
      expect(names(work.id), ['Customers', 'Suppliers']);
      expect(onPage(find.text('Customers')), findsOneWidget);

      await tapKey(tester, 'page-more');
      await tapKey(tester, 'page-more-new');
      await submit(tester, 'Contracts');
      expect(names(work.id), ['Contracts', 'Customers', 'Suppliers']);
      expect(onPage(find.text('Contracts')), findsOneWidget);

      await tapKey(tester, 'page-more');
      await tapKey(tester, 'page-more-rename');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('folder-name-popover')), findsNothing);
      expect(pageTitle(tester), 'Work');

      await tapKey(tester, 'page-more');
      await tapKey(tester, 'page-more-delete');
      await tapKey(tester, 'folder-delete-confirm');
      expect(goldenFolders.tree.byId(work.id), isNull);
      expect(page(), findsNothing, reason: "the deleted folder's tab closed");
    });

    testWidgets("the View icon sits in the list's title row before New note, "
        "and at the end of a folder's page header, and Group by is in its "
        "menu, on no day's heading", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.file([goldenNotes.create(body: 'Roadmap').id], work.id);
      await tester.pumpAndSettle();
      final view = find.byKey(const ValueKey('notes-view'));
      final newNote = tester.getRect(
        find.byKey(const ValueKey('sidebar-new-note')),
      );
      expect(tester.getCenter(view).dy, closeTo(newNote.center.dy, 0.5));
      expect(tester.getRect(view).right, lessThanOrEqualTo(newNote.left));
      expect(find.byKey(const ValueKey('sidebar-search-box')), findsNothing);
      expect(
        find.descendant(of: find.byType(NotesGroupHeading), matching: view),
        findsNothing,
      );

      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');
      expect(onPage(view), findsOneWidget);
      await tester.tap(onPage(view));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('notes-grouping-byDate')),
        findsOneWidget,
      );
      // A folder's page leaves out Archive and Hidden, whose notes are in no
      // folder.
      expect(find.byKey(const ValueKey('notes-filter-archive')), findsNothing);
    });

    testWidgets("the bar at the page's foot keeps left of Add notes, beside "
        'the page or over it, and comes back to the middle once it goes', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.file([goldenNotes.create(body: 'Roadmap').id], work.id);
      goldenPrefs.addNotesShown = true;
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${work.id}');
      final bar = find.byKey(const ValueKey('kapy-page-bar'));
      final panel = find.byKey(const ValueKey('add-notes'));
      expect(panel, findsOneWidget);
      expect(tester.getRect(bar).right, lessThan(tester.getRect(panel).left));

      // At 900 the page left of Add notes is under the bar's least width,
      // so the bar stands down; at 700, with the list put away, it is back.
      tester.view.physicalSize = const Size(900, 900);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(bar, findsNothing);
      tester.view.physicalSize = const Size(700, 900);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(tester.getRect(bar).right, lessThan(tester.getRect(panel).left));

      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      await tapKey(tester, 'add-notes-close');
      expect(panel, findsNothing);
      final page = tester.getRect(find.byType(PagePane));
      expect(tester.getCenter(bar).dx, closeTo(page.center.dx, 1));
    });

    testWidgets("a span's chip sits under the list's title, and the "
        "archive's View menu has no Group by", (tester) async {
      await pumpWindow(tester);
      goldenNotes.archive(goldenNotes.create(body: 'Old receipts').id);
      goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      for (final key in [
        'notes-view',
        'notes-filter-when',
        'notes-filter-when-thisMonth',
      ]) {
        await tapKey(tester, key);
      }
      final title = tester.getRect(
        find.byKey(const ValueKey('sidebar-space-title')),
      );
      final chip = tester.getRect(
        find.byKey(const ValueKey('notes-filter-chip')),
      );
      expect(chip.top, greaterThanOrEqualTo(title.bottom));
      expect(chip.left, title.left);

      await tapKey(tester, 'notes-view');
      await tapKey(tester, 'notes-filter-archive');
      await tapKey(tester, 'notes-view');
      expect(find.byKey(const ValueKey('notes-filter-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('notes-grouping-byDate')), findsNothing);
    });

    testWidgets('an empty folder and a note keep the chevron slot, so their '
        "icons line up with their siblings', 20 wide beside the rail", (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final acme = goldenFolders.create('Acme', parentId: clients.id)!;
      final product = goldenFolders.create('Product')!;
      final offsite = goldenNotes.create(body: 'Offsite agenda');
      goldenFolders.file([offsite.id], clients.id);
      goldenPrefs
        ..setFolderOpen(work.id, true)
        ..setFolderOpen(clients.id, true);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');

      double left(Finder row, KapyIconData data) => tester
          .getRect(
            find.descendant(
              of: row,
              matching: find.byWidgetPredicate(
                (widget) => widget is KapyIcon && widget.icon == data,
              ),
            ),
          )
          .left;
      Finder rowFor(Folder folder) =>
          find.byKey(ValueKey('folder-${folder.id}'));
      double folderIcon(Folder folder) =>
          left(rowFor(folder), KapyIcons.folderOutlined);
      expect(folderIcon(product), folderIcon(work));
      expect(folderIcon(work) - tester.getRect(rowFor(work)).left, 8 + 20);
      expect(left(rowOf(offsite.id), KapyIcons.noteOutlined), folderIcon(acme));
    });

    testWidgets("the tree and the switch keep r3's measures", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final filed = goldenNotes.create(body: 'Pricing ideas');
      goldenFolders.file([filed.id], clients.id);
      goldenPrefs
        ..setFolderOpen(work.id, true)
        ..setFolderOpen(clients.id, true);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');

      Rect icon(Finder row, KapyIconData data) => tester.getRect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) => widget is KapyIcon && widget.icon == data,
          ),
        ),
      );
      final workRow = find.byKey(ValueKey('folder-${work.id}'));
      final clientsRow = find.byKey(ValueKey('folder-${clients.id}'));
      final clientsIcon = icon(clientsRow, KapyIcons.folderOutlined);
      expect(tester.getSize(workRow).height, 32);
      expect(
        tester.getRect(clientsRow).top - tester.getRect(workRow).bottom,
        2,
      );
      expect(
        clientsIcon.left - icon(workRow, KapyIcons.folderOutlined).left,
        16,
      );
      expect(
        icon(rowOf(filed.id), KapyIcons.noteOutlined).left - clientsIcon.left,
        16,
      );
      expect(tester.getSize(rowOf(filed.id)).height, 32);

      // The switch is a 32 tall track, a note and a folder icon before the
      // words, its sides 3 in from the track.
      final bar = find.byKey(const ValueKey('notes-folders-switch'));
      expect(tester.getSize(bar).height, 32);
      expect(
        find.descendant(of: bar, matching: find.byType(KapyIcon)),
        findsNWidgets(2),
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('notes-switch-folders')))
            .height,
        26,
      );
    });

    Finder listed(String noteId) =>
        find.descendant(of: find.byType(Sidebar), matching: rowOf(noteId));

    /// Presses on [noteId]'s row in the list and moves sideways, which picks
    /// the note up.
    Future<TestGesture> grab(WidgetTester tester, String noteId) async {
      final drag = await tester.startGesture(
        tester.getCenter(listed(noteId)),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(12, 2));
      await tester.pump();
      return drag;
    }

    /// How faded [noteId]'s row in the list is.
    double fade(WidgetTester tester, String noteId) => tester
        .widget<Opacity>(
          find
              .descendant(of: listed(noteId), matching: find.byType(Opacity))
              .first,
        )
        .opacity;

    Future<void> openFolder(WidgetTester tester, Folder folder) async {
      await tapKey(tester, 'notes-switch-folders');
      await tapKey(tester, 'folder-${folder.id}');
    }

    final panel = find.byKey(const ValueKey('add-notes'));
    final addButton = find.byKey(const ValueKey('add-notes-add'));
    Finder tick(String noteId) => find.byKey(ValueKey('add-note-$noteId'));
    String addLabel(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(of: addButton, matching: find.byType(Text)),
        )
        .data!;

    testWidgets('a folder opens with Add notes at its right, listing the '
        'notes in no folder newest first; the ticked ones go in together, '
        'and Undo takes them back out', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients')!;
      final call = goldenNotes.create(body: 'Call with Arjun');
      final dentist = goldenNotes.create(body: 'Dentist');
      final pricing = goldenNotes.create(body: 'Pricing ideas');
      goldenFolders.file([call.id], clients.id);
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      Finder inPanel(Finder finder) =>
          find.descendant(of: panel, matching: finder);

      expect(inPanel(find.text('Add notes to Work')), findsOneWidget);
      expect(inPanel(find.text('2 not in a notebook')), findsOneWidget);
      expect(tick(call.id), findsNothing);
      expect(
        tester.getRect(tick(pricing.id)).top,
        lessThan(tester.getRect(tick(dentist.id)).top),
      );
      expect(tester.getSize(tick(dentist.id)).height, 48);
      expect(tester.getRect(panel).right, tester.getRect(page()).right);
      // One Add notes at a time: the page's own waits for the panel's ×.
      expect(find.byKey(const ValueKey('folder-page-add-notes')), findsNothing);
      expect(addLabel(tester), 'Add notes');

      await tester.tap(tick(dentist.id));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(tick(dentist.id)),
        isSemantics(isChecked: true),
      );
      expect(addLabel(tester), 'Add 1 note');
      await tapKey(tester, 'add-notes-select-all');
      expect(addLabel(tester), 'Add 2 notes');
      expect(find.byKey(const ValueKey('add-notes-select-all')), findsNothing);

      await tester.tap(addButton);
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), work.id);
      expect(goldenFolders.tree.folderOf(pricing.id), work.id);
      expect(find.text('Added 2 notes to “Work”'), findsOneWidget);
      expect(inPanel(find.text('Every note is in a notebook')), findsOneWidget);
      expect(addButton, findsNothing);
      expect(onPage(find.text('Dentist')), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), isNull);
      expect(goldenFolders.tree.folderOf(pricing.id), isNull);
      expect(tick(dentist.id), findsOneWidget);
      expect(addLabel(tester), 'Add notes');
    });

    testWidgets('Add notes finds notes by what is in them, keeps what was '
        'ticked through a search, and offers Add only with something to '
        'add', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final dentist = goldenNotes.create(body: 'Dentist\nThursday 4pm');
      final gym = goldenNotes.create(body: 'Gym plan');
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      final field = find.byKey(const ValueKey('add-notes-field'));

      await tester.enterText(field, 'thursday');
      await tester.pumpAndSettle();
      expect(tick(dentist.id), findsOneWidget);
      expect(tick(gym.id), findsNothing);
      await tester.tap(tick(dentist.id));
      await tester.pumpAndSettle();

      await tester.enterText(field, 'zebra');
      await tester.pumpAndSettle();
      expect(find.text('No notes match “zebra”'), findsOneWidget);
      expect(addLabel(tester), 'Add 1 note');
      await tapKey(tester, 'add-notes-field-clear');
      expect(tick(gym.id), findsOneWidget);
      await tester.tap(tick(dentist.id));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'zebra');
      await tester.pumpAndSettle();
      expect(addButton, findsNothing);

      goldenFolders.file([dentist.id, gym.id], work.id);
      await tester.pumpAndSettle();
      expect(find.text('Every note is in a notebook'), findsOneWidget);
      expect(field, findsNothing);
      expect(addButton, findsNothing);
    });

    testWidgets('New folder spans the list under its title on the Folders '
        'side, names a folder at the top of the tree, and opens it with Add '
        'notes; its × puts Add notes away for the page to bring back', (
      tester,
    ) async {
      await pumpWindow(tester);
      goldenNotes.create(body: 'Dentist');
      goldenPrefs.addNotesShown = false;
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('folders-new'));
      expect(button, findsNothing);

      await tapKey(tester, 'notes-switch-folders');
      expect(find.text('No notebooks yet'), findsOneWidget);
      expect(
        find.text('Make a notebook, then pick the notes that go in it.'),
        findsOneWidget,
      );
      final title = tester.getRect(
        find.byKey(const ValueKey('sidebar-space-title')),
      );
      final list = tester.getRect(find.byType(Sidebar));
      final box = tester.getRect(button);
      expect(box.left, title.left);
      expect(box.right, list.right - 16);
      expect(box.top, greaterThan(title.bottom));
      expect(box.height, 32);

      await tapKey(tester, 'folders-new');
      await submit(tester, 'Ideas');
      expect(names(null), ['Ideas']);
      expect(pageTitle(tester), 'Ideas');
      expect(goldenPrefs.addNotesShown, isTrue);
      expect(panel, findsOneWidget);
      expect(
        onPage(find.text('Nothing in this notebook yet.')),
        findsOneWidget,
      );
      expect(
        onPage(
          find.text(
            'Tick notes on the right and add them, or drag notes here.',
          ),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('folder-page-holds')), findsNothing);

      await tapKey(tester, 'add-notes-close');
      expect(panel, findsNothing);
      expect(goldenPrefs.addNotesShown, isFalse);
      expect(
        onPage(find.text('Use Add notes, or drag notes here.')),
        findsOneWidget,
      );
      await tapKey(tester, 'folder-page-add-notes');
      expect(panel, findsOneWidget);
      expect(goldenPrefs.addNotesShown, isTrue);
    });

    group('the title line of a folder page', () {
      const longName = 'Work projects for the quarter';
      final add = find.byKey(const ValueKey('folder-page-add-notes'));
      final title = find.byKey(const ValueKey('folder-page-title'));

      Future<void> pumpPage(
        WidgetTester tester,
        String name,
        double width,
      ) async {
        await pumpForGolden(
          tester,
          size: const Size(1440, 900),
          brightness: Brightness.light,
          withNote: false,
          platform: debugDefaultTargetPlatformOverride,
        );
        final folder = goldenFolders.create(name)!;
        goldenNotes.create(body: 'Dentist');
        goldenPrefs.addNotesShown = false;
        await tester.pumpAndSettle();
        await openFolder(tester, folder);
        tester.view.physicalSize = Size(width, 700);
        await tester.pumpAndSettle();
      }

      Finder label() =>
          find.descendant(of: add, matching: find.text('Add notes'));

      bool cut(WidgetTester tester) =>
          tester.renderObject<RenderParagraph>(title).didExceedMaxLines;

      testWidgets('where the name and the labelled button both fit, Add '
          'notes keeps its label and the name its whole line', (tester) async {
        await pumpPage(tester, 'Work', 600);
        expect(label(), findsOneWidget);
        expect(cut(tester), isFalse);
        expect(tester.getSize(add).height, 30);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a short name keeps the label even at 400', (tester) async {
        await pumpPage(tester, 'Q1', 400);
        expect(label(), findsOneWidget);
        expect(cut(tester), isFalse);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('where they would not, Add notes is an icon with its label '
          'in a tooltip, as tall as before, and the name keeps the room', (
        tester,
      ) async {
        await pumpPage(tester, longName, 400);
        expect(label(), findsNothing);
        expect(tester.getSize(add).height, 30);
        expect(
          find.descendant(
            of: find.byType(FolderPage),
            matching: find.byTooltip('Add notes'),
          ),
          findsOneWidget,
        );
        expect(tester.getSemantics(add).label, 'Add notes');
        expect(tester.getSize(title).width, greaterThan(100));
        expect(
          tester.getTopRight(title).dx + 12,
          tester.getTopLeft(find.byKey(const ValueKey('notes-view'))).dx,
        );
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a name too long even beside the icons ends in an '
          'ellipsis, the buttons still icons', (tester) async {
        await pumpPage(tester, '$longName and the year after it', 600);
        expect(cut(tester), isTrue);
        expect(label(), findsNothing);
        expect(find.byTooltip('Add notes'), findsOneWidget);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('the icons do what the labelled buttons did', (tester) async {
        await pumpPage(tester, longName, 400);
        await tester.tap(find.byKey(const ValueKey('notes-view')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('notes-filter-menu')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(goldenPrefs.addNotesShown, isTrue);
        expect(panel, findsOneWidget);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a filter chip gives way to the name, down to its ×', (
        tester,
      ) async {
        await pumpPage(tester, longName, 400);
        final bare = tester.getSize(title).width;
        await tapKey(tester, 'notes-view');
        await tapKey(tester, 'media-filter-voice');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        final chip = find.byKey(const ValueKey('notes-filter-chip'));
        expect(chip, findsOneWidget);
        expect(tester.getSize(chip).width, NotesFilterChip.least);
        expect(tester.getSize(title).width, bare - 8 - NotesFilterChip.least);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.desktop());
    });

    testWidgets('where the page would keep less than 360 beside it, Add '
        'notes waits to be asked, then stands over its right edge instead '
        '(KAP-726)', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(900, 700),
        brightness: Brightness.dark,
        withNote: false,
      );
      final work = goldenFolders.create('Work')!;
      goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      expect(panel, findsNothing);
      await tester.tap(find.byKey(const ValueKey('folder-page-add-notes')));
      await tester.pumpAndSettle();

      final over = tester.getRect(panel);
      final whole = tester.getRect(page());
      expect(over.width, 320);
      expect(over.right, whole.right - 12);
      expect(over.top, whole.top + 12);
    });

    testWidgets('a notice centres on the page between the list and Add '
        'notes, at its right or over its right edge', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      goldenNotes.create(body: 'Pricing ideas');
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      await tester.tap(tick(dentist.id));
      await tester.pumpAndSettle();
      await tester.tap(addButton);
      await tester.pumpAndSettle();
      final notice = find.byKey(const ValueKey('toast-surface'));
      expect(notice, findsOneWidget);

      // At 1080 the page keeps 668 beside the list, too little for Add notes
      // to stand beside it, and 336 between the list and Add notes over it.
      for (final width in [1440.0, 1080.0]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        final list = tester.getRect(find.byType(Sidebar)).right;
        final add = tester.getRect(panel).left;
        expect(
          tester.getCenter(notice).dx,
          closeTo((list + add) / 2, 1),
          reason: '$width',
        );
        expect(
          tester.getRect(notice).left,
          greaterThanOrEqualTo(list + 16),
          reason: '$width',
        );
        expect(
          tester.getRect(notice).right,
          lessThanOrEqualTo(add - 16),
          reason: '$width',
        );
      }
      expect(tester.getRect(panel).right, tester.getRect(page()).right - 12);
    });

    testWidgets('a note dragged from the list and held over Folders turns '
        'the list to the tree, where a folder it is let go on files it', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();

      final drag = await grab(tester, dentist.id);
      expect(find.byType(NoteDragFeedback), findsOneWidget);
      expect(fade(tester, dentist.id), 0.45);
      await drag.moveTo(
        tester.getCenter(find.byKey(const ValueKey('notes-switch-folders'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(goldenPrefs.foldersShown, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(goldenPrefs.foldersShown, isTrue);

      await drag.moveTo(
        tester.getCenter(find.byKey(ValueKey('folder-${work.id}'))),
      );
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), work.id);
      expect(find.text('Moved to “Work”'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), isNull);
    });

    group('a tab dragged onto a folder', () {
      Finder tabOf(String title) =>
          find.descendant(of: tabRow(), matching: find.text(title));

      Finder folderRow(Folder folder) =>
          find.byKey(ValueKey('folder-${folder.id}'));

      /// Whether the folder's row is filled as a row a note can drop on is.
      bool lit(WidgetTester tester, Folder folder) {
        final row = find
            .descendant(of: folderRow(folder), matching: find.byType(Container))
            .first;
        final fill =
            (tester.widget<Container>(row).decoration as BoxDecoration?)?.color;
        return fill == tester.element(row).palette.selectedBackground;
      }

      /// Takes hold of the tab [title], steps off the row, and carries it to
      /// [to].
      Future<TestGesture> carry(
        WidgetTester tester,
        String title,
        Offset to,
      ) async {
        final drag = await tester.startGesture(
          tester.getCenter(tabOf(title)),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(0, 60));
        await tester.pump();
        await drag.moveTo(to);
        await tester.pump();
        return drag;
      }

      Future<(Folder, List<String>)> openWith(
        WidgetTester tester, {
        int notes = 1,
      }) async {
        await pumpWindow(tester);
        final work = goldenFolders.create('Work')!;
        goldenFolders.create('Personal');
        final ids = [
          for (final title in ['Dentist', 'Pricing ideas'].take(notes))
            goldenNotes.create(body: title).id,
        ];
        await tester.pumpAndSettle();
        for (final id in ids.reversed) {
          await tester.tap(rowOf(id));
          await tester.pumpAndSettle();
        }
        await tapKey(tester, 'notes-switch-folders');
        return (work, ids);
      }

      testWidgets('lights the folder under it, and let go there files the '
          'note as Move to folder… does, the tab staying open where it was; '
          'Undo puts the note back, and a drop on the folder it is already '
          'in does nothing', (tester) async {
        final (work, [dentist, pricing]) = await openWith(tester, notes: 2);
        final row = tabTitles(tester);
        expect(row, unorderedEquals(['Dentist', 'Pricing ideas']));

        final drag = await carry(
          tester,
          'Pricing ideas',
          tester.getCenter(folderRow(work)),
        );
        expect(find.byType(NoteDragFeedback), findsOneWidget);
        expect(lit(tester, work), isTrue);
        await drag.up();
        await tester.pumpAndSettle();
        expect(lit(tester, work), isFalse);
        expect(goldenFolders.tree.folderOf(pricing), work.id);
        expect(goldenFolders.tree.folderOf(dentist), isNull);
        expect(find.text('Moved to “Work”'), findsOneWidget);
        expect(tabTitles(tester), row);

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(goldenFolders.tree.folderOf(pricing), isNull);
        expect(tabTitles(tester), row);

        goldenFolders.file([pricing], work.id);
        await tester.pumpAndSettle();
        final again = await carry(
          tester,
          'Pricing ideas',
          tester.getCenter(folderRow(work)),
        );
        expect(lit(tester, work), isFalse);
        await again.up();
        await tester.pumpAndSettle();
        expect(goldenFolders.tree.folderOf(pricing), work.id);
        expect(find.textContaining('Moved to'), findsNothing);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('Esc, or a drop anywhere else, leaves everything as it '
          'was', (tester) async {
        final (work, [dentist]) = await openWith(tester);

        var drag = await carry(
          tester,
          'Dentist',
          tester.getCenter(folderRow(work)),
        );
        expect(lit(tester, work), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(lit(tester, work), isFalse);
        expect(find.byType(NoteDragFeedback), findsNothing);
        await drag.up();
        await tester.pumpAndSettle();
        expect(goldenFolders.tree.folderOf(dentist), isNull);
        expect(find.textContaining('Moved to'), findsNothing);
        expect(tabTitles(tester), ['Dentist']);

        drag = await carry(tester, 'Dentist', const Offset(120, 840));
        expect(lit(tester, work), isFalse);
        await drag.up();
        await tester.pumpAndSettle();
        expect(goldenFolders.tree.folderOf(dentist), isNull);
        expect(find.textContaining('Moved to'), findsNothing);
        expect(tabTitles(tester), ['Dentist']);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('dragged along the row it still reorders the tabs and '
          'files nothing', (tester) async {
        final (work, [dentist, pricing]) = await openWith(tester, notes: 2);

        final drag = await tester.startGesture(
          tester.getCenter(tabOf('Pricing ideas')),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(-12, 0));
        await tester.pump();
        await drag.moveTo(tester.getTopLeft(tabOf('Dentist')));
        await tester.pump();
        expect(lit(tester, work), isFalse);
        await drag.up();
        await tester.pumpAndSettle();
        expect(tabTitles(tester), ['Pricing ideas', 'Dentist']);
        expect(goldenFolders.tree.folderOf(dentist), isNull);
        expect(goldenFolders.tree.folderOf(pricing), isNull);
        expect(find.textContaining('Moved to'), findsNothing);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a pinned tab files its note the same way, and stays '
          'pinned', (tester) async {
        final (work, [dentist]) = await openWith(tester);
        await rightClick(tester, tabOf('Dentist'));
        await tapKey(tester, 'tab-menu-pin');
        expect(tester.widget<NoteTabRow>(tabRow()).tabs.single.pinned, isTrue);

        final drag = await carry(
          tester,
          'Dentist',
          tester.getCenter(folderRow(work)),
        );
        await drag.up();
        await tester.pumpAndSettle();
        expect(goldenFolders.tree.folderOf(dentist), work.id);
        expect(find.text('Moved to “Work”'), findsOneWidget);
        expect(tester.widget<NoteTabRow>(tabRow()).tabs.single.pinned, isTrue);
      }, variant: TargetPlatformVariant.desktop());
    });

    testWidgets('picked notes drag together, each faded where it is listed, '
        'into the open folder or onto a folder card on its page; Undo puts '
        'each back in its own folder', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final personal = goldenFolders.create('Personal')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      final gym = goldenNotes.create(body: 'Gym plan');
      final call = goldenNotes.create(body: 'Call with Arjun');
      goldenFolders
        ..file([gym.id], personal.id)
        ..file([call.id], work.id);
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      await tapKey(tester, 'notes-switch-notes');
      final ring = find.byKey(const ValueKey('folder-page-drop'));
      final title = find.byKey(const ValueKey('folder-page-title'));

      // A note already in the folder has nowhere new to go there.
      var drag = await grab(tester, call.id);
      await drag.moveTo(tester.getCenter(title));
      await tester.pump();
      expect(ring, findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(call.id), work.id);

      // A press swept down the list picks the rows it crosses.
      final sweep = await tester.startGesture(
        tester.getCenter(listed(gym.id)),
        kind: PointerDeviceKind.mouse,
      );
      await sweep.moveBy(const Offset(0, 6));
      await tester.pump();
      await sweep.moveTo(tester.getCenter(listed(dentist.id)));
      await tester.pump();
      await sweep.up();
      await tester.pumpAndSettle();
      drag = await grab(tester, gym.id);
      expect(
        find.descendant(
          of: find.byType(NoteDragFeedback),
          matching: find.text('2 notes'),
        ),
        findsOneWidget,
      );
      expect(fade(tester, dentist.id), 0.45);
      expect(fade(tester, gym.id), 0.45);
      expect(fade(tester, call.id), 1);
      await drag.moveTo(tester.getCenter(title));
      await tester.pump();
      expect(ring, findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(ring, findsNothing);
      expect(fade(tester, dentist.id), 1);
      expect(goldenFolders.tree.folderOf(dentist.id), work.id);
      expect(goldenFolders.tree.folderOf(gym.id), work.id);
      expect(find.text('Moved 2 notes to “Work”'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), isNull);
      expect(goldenFolders.tree.folderOf(gym.id), personal.id);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      drag = await grab(tester, dentist.id);
      await drag.moveTo(
        tester.getCenter(find.byKey(ValueKey('folder-card-${clients.id}'))),
      );
      await tester.pump();
      expect(ring, findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), clients.id);
      expect(find.text('Moved to “Clients”'), findsOneWidget);
    });

    testWidgets(
      "a card clicked with a slip on its folder's page stays where it "
      'is, from the folder or one inside it, and of picked notes dropped '
      'on the page only the ones from outside move',
      (tester) async {
        await pumpWindow(tester);
        final work = goldenFolders.create('Work')!;
        final clients = goldenFolders.create('Clients', parentId: work.id)!;
        final brief = goldenNotes.create(body: 'Acme brief');
        final call = goldenNotes.create(body: 'Call with Arjun');
        final dentist = goldenNotes.create(body: 'Dentist');
        goldenFolders
          ..file([brief.id], clients.id)
          ..file([call.id], work.id);
        await tester.pumpAndSettle();
        await openFolder(tester, work);
        final page = find.byKey(ValueKey('folder-page-${work.id}'));
        final ring = find.byKey(const ValueKey('folder-page-drop'));
        for (final (note, slip) in [
          (brief, const Offset(2, 0)),
          (brief, const Offset(3, 1)),
          (call, const Offset(2, 0)),
        ]) {
          final click = await tester.startGesture(
            tester.getCenter(
              find.descendant(of: page, matching: rowOf(note.id)),
            ),
            kind: PointerDeviceKind.mouse,
          );
          await click.moveBy(slip);
          await tester.pump();
          expect(ring, findsNothing, reason: '${note.title} $slip');
          await click.up();
          await tester.pumpAndSettle();
        }
        expect(goldenFolders.tree.folderOf(brief.id), clients.id);
        expect(goldenFolders.tree.folderOf(call.id), work.id);
        expect(find.textContaining('Moved'), findsNothing);

        await tapKey(tester, 'notes-switch-notes');
        final sweep = await tester.startGesture(
          tester.getCenter(listed(dentist.id)),
          kind: PointerDeviceKind.mouse,
        );
        await sweep.moveBy(const Offset(0, 6));
        await tester.pump();
        await sweep.moveTo(tester.getCenter(listed(brief.id)));
        await tester.pump();
        await sweep.up();
        await tester.pumpAndSettle();
        final drag = await grab(tester, dentist.id);
        expect(
          find.descendant(
            of: find.byType(NoteDragFeedback),
            matching: find.text('3 notes'),
          ),
          findsOneWidget,
        );
        await drag.moveTo(
          tester.getCenter(find.byKey(const ValueKey('folder-page-title'))),
        );
        await tester.pump();
        expect(ring, findsOneWidget);
        await drag.up();
        await tester.pumpAndSettle();
        expect(goldenFolders.tree.folderOf(dentist.id), work.id);
        expect(goldenFolders.tree.folderOf(brief.id), clients.id);
        expect(goldenFolders.tree.folderOf(call.id), work.id);
        expect(find.text('Moved to “Work”'), findsOneWidget);
      },
    );

    testWidgets("a folder's row in the tree still takes a note up out of a "
        'folder inside it, dragged from the page', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final brief = goldenNotes.create(body: 'Acme brief');
      goldenFolders.file([brief.id], clients.id);
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      final drag = await tester.startGesture(
        tester.getCenter(
          find.descendant(
            of: find.byKey(ValueKey('folder-page-${work.id}')),
            matching: rowOf(brief.id),
          ),
        ),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(12, 2));
      await tester.pump();
      await drag.moveTo(
        tester.getCenter(find.byKey(ValueKey('folder-${work.id}'))),
      );
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(brief.id), work.id);
      expect(find.text('Moved to “Work”'), findsOneWidget);
    });

    testWidgets("one of Add notes' ticked rows drags every ticked note with "
        'it, and an unticked row goes alone', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final personal = goldenFolders.create('Personal')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      final groceries = goldenNotes.create(body: 'Groceries');
      final books = goldenNotes.create(body: 'Book list');
      final gifts = goldenNotes.create(body: 'Gift ideas');
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      for (final note in [dentist, groceries, books]) {
        await tester.tap(tick(note.id));
        await tester.pump();
      }
      final personalRow = find.byKey(ValueKey('folder-${personal.id}'));
      Future<void> dragRow(String noteId, String count) async {
        final drag = await tester.startGesture(
          tester.getCenter(tick(noteId)),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(12, 2));
        await tester.pump();
        expect(
          find.descendant(
            of: find.byType(NoteDragFeedback),
            matching: find.text(count),
          ),
          findsOneWidget,
          reason: count,
        );
        await drag.moveTo(tester.getCenter(personalRow));
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
      }

      await dragRow(groceries.id, '3 notes');
      for (final note in [dentist, groceries, books]) {
        expect(goldenFolders.tree.folderOf(note.id), personal.id);
      }
      expect(goldenFolders.tree.folderOf(gifts.id), isNull);
      expect(find.text('Moved 3 notes to “Personal”'), findsOneWidget);

      await dragRow(gifts.id, 'Gift ideas');
      expect(goldenFolders.tree.folderOf(gifts.id), personal.id);
    });

    testWidgets('filing notes counts only the ones that move, and Undo puts '
        'back only those', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final personal = goldenFolders.create('Personal')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      final gym = goldenNotes.create(body: 'Gym plan');
      final call = goldenNotes.create(body: 'Call with Arjun');
      goldenFolders
        ..file([gym.id], personal.id)
        ..file([call.id], work.id);
      await tester.pumpAndSettle();
      fileNotes(tester.element(find.byType(Sidebar)), goldenFolders, [
        dentist.id,
        gym.id,
        call.id,
      ], work.id);
      await tester.pumpAndSettle();
      expect(find.text('Moved 2 notes to “Work”'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), isNull);
      expect(goldenFolders.tree.folderOf(gym.id), personal.id);
      expect(goldenFolders.tree.folderOf(call.id), work.id);
    });

    testWidgets('Add notes works from the keyboard: Tab reaches a note, Space '
        'ticks it, and Enter on Add adds it', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      await tester.tap(find.byKey(const ValueKey('add-notes-field')));
      await tester.pumpAndSettle();

      Future<void> tabTo(Finder target) async {
        bool focused() {
          final at = FocusManager.instance.primaryFocus?.context;
          return at != null &&
              find
                  .descendant(
                    of: target,
                    matching: find.byElementPredicate(
                      (element) => identical(element, at),
                    ),
                  )
                  .evaluate()
                  .isNotEmpty;
        }

        for (var step = 0; step < 8 && !focused(); step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        expect(focused(), isTrue);
      }

      await tabTo(tick(dentist.id));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(addLabel(tester), 'Add 1 note');
      await tabTo(addButton);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), work.id);
      expect(find.text('Added to “Work”'), findsOneWidget);
    });

    testWidgets('at 2× text, Add notes, its rows and New folder keep their '
        'words whole', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final dentist = goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      await openFolder(tester, work);
      await tester.tap(tick(dentist.id));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(tick(dentist.id)).height, greaterThan(48));
      for (final finder in [
        find.byKey(const ValueKey('folders-new')),
        tick(dentist.id),
        addButton,
      ]) {
        final box = tester.getRect(finder);
        for (final text in tester.widgetList<Text>(
          find.descendant(of: finder, matching: find.byType(Text)),
        )) {
          final rect = tester.getRect(find.byWidget(text));
          expect(box.contains(rect.topLeft), isTrue, reason: text.data);
          expect(
            box.inflate(0.5).contains(rect.bottomRight),
            isTrue,
            reason: text.data,
          );
        }
      }
    });

    testWidgets('a note in the tree lights its whole row under the pointer, '
        'not only its words', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final call = goldenNotes.create(body: 'Call');
      goldenFolders.file([call.id], work.id);
      goldenPrefs.setFolderOpen(work.id, true);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notes-switch-folders');
      final face = find.descendant(
        of: rowOf(call.id),
        matching: find.byType(TreeNoteFace),
      );
      final width = tester.getSize(face).width;
      expect(width, greaterThan(200));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(face));
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
      expect(tester.getSize(face).width, width);

      // The notes list's rows and cards keep theirs too.
      await mouse.moveTo(Offset.zero);
      await tapKey(tester, 'notes-switch-notes');
      final listFace = find.descendant(
        of: listed(call.id),
        matching: find.byWidgetPredicate((widget) => widget is NoteListRowFace),
      );
      final listWidth = tester.getSize(listFace).width;
      await mouse.moveTo(tester.getCenter(listFace));
      await tester.pumpAndSettle();
      expect(tester.getSize(listFace).width, listWidth);
    });
  });
}
