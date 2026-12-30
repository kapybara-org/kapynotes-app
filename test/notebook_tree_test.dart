import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/note_tabs.dart' show NoteTabRow;
import 'package:kapy_notes/ui/chrome_capsule.dart' show CapsuleButton;
import 'package:kapy_notes/ui/notebook_actions.dart';
import 'package:kapy_notes/ui/notebook_page.dart';
import 'package:kapy_notes/ui/notebook_tree.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow, SidebarWindowBar;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore, pressShortcut;
import 'golden_test.dart';
import 'test_fonts.dart';
import 'support/offered_name.dart';

void main() {
  setUpAll(loadTestFonts);

  test('counts take in everything inside a notebook, and the notes in none; '
      'drawings never count', () async {
    final store = MemoryStore();
    final notes = NotesStore(store);
    await notes.load();
    final folders = FolderStore(store);
    final work = folders.create('Work')!;
    final clients = folders.create('Clients', parentId: work.id)!;
    final acme = folders.create('Acme', parentId: clients.id)!;
    final personal = folders.create('Personal')!;
    final call = notes.create(body: 'Call with Arjun');
    final kickoff = notes.create(body: 'Acme kickoff');
    final roadmap = notes.create(body: 'Roadmap');
    notes
      ..create(body: 'Dentist')
      ..create(body: 'Groceries');
    final sketch = notes.create(drawing: true);
    folders
      ..file([call.id, sketch.id], clients.id)
      ..file([kickoff.id], acme.id)
      ..file([roadmap.id], work.id);

    final counts = notebookCounts(folders.tree, notes.notes);
    expect(counts.deep[work.id], 3);
    expect(counts.deep[clients.id], 2);
    expect(counts.deep[acme.id], 1);
    expect(counts.deep[personal.id], isNull);
    expect(counts.loose, 2);
  });

  test("a notebook's menu on a computer: open, make, name, cover, move, pin, "
      'add and delete, with no Share and no photo; the deepest has nothing '
      'more inside', () {
    List<String> labels({required bool inside}) => [
      for (final group in desktopNotebookActions(pinned: false, inside: inside))
        for (final action in group) action.label,
    ];
    expect(labels(inside: true), [
      'Open',
      'Open in new tab',
      'New notebook inside',
      'Rename',
      'Change cover…',
      'Move to…',
      'Pin',
      'Add notes…',
      'Delete',
    ]);
    expect(labels(inside: false), isNot(contains('New notebook inside')));
    final pinned = desktopNotebookActions(pinned: true, inside: true);
    expect(pinned.expand((group) => group).map((action) => action.label), [
      ...labels(inside: true).map((label) => label == 'Pin' ? 'Unpin' : label),
    ]);
    final move = desktopNotebookActions(
      pinned: false,
      inside: true,
    ).expand((group) => group).singleWhere((action) => action.value == 'move');
    expect(move.submenu, isTrue);
  });

  group('beside the rail', () {
    Future<void> pumpWindow(WidgetTester tester) => pumpForGolden(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.dark,
      withNote: false,
    );

    Future<void> tapKey(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    final tree = find.byKey(const ValueKey('notebooks-tree'));
    Finder inTree(Finder finder) => find.descendant(of: tree, matching: finder);
    Finder row(Folder folder) =>
        find.byKey(ValueKey('notebook-row-${folder.id}'));

    String? pageTitle(WidgetTester tester) {
      final title = find.byKey(const ValueKey('notebook-page-title'));
      return title.evaluate().isEmpty ? null : tester.widget<Text>(title).data;
    }

    Finder rowOf(String noteId) => find.byWidgetPredicate(
      (widget) => widget is NoteRow && widget.note.id == noteId,
    );

    testWidgets('Notebooks on the rail and its shortcut turn the sidebar into '
        'the tree, lit on the rail in place of Notes', (tester) async {
      await pumpWindow(tester);
      final semantics = tester.ensureSemantics();
      goldenFolders.create('Work');
      await tester.pumpAndSettle();
      expect(tree, findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              (widget.message ?? '').startsWith('Notebooks  '),
        ),
        findsOneWidget,
        reason: 'its tooltip names its shortcut',
      );

      await pressShortcut(
        tester,
        ShortcutPrefs.defaultFor(ShortcutAction.showNotebooks)!,
      );
      await tester.pumpAndSettle();
      expect(tree, findsOneWidget);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('rail-notebooks'))),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('rail-notes'))),
        isSemantics(isSelected: false),
      );

      await tapKey(tester, 'rail-notes');
      expect(tree, findsNothing);
      await tapKey(tester, 'rail-notebooks');
      expect(tree, findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the bar over the tree reads Notebooks, then New notebook; '
        "New note is in the window's row after the way to the list, its "
        'tooltip naming the notebook in front', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final newNotebook = find.byKey(const ValueKey('sidebar-new-notebook'));
      final newNote = find.byKey(const ValueKey('page-new'));
      final hide = find.byKey(const ValueKey('page-show-list'));
      expect(
        tester.getRect(find.text('Notebooks').first).right,
        lessThan(tester.getRect(newNotebook).left),
      );
      for (final control in [newNote, hide]) {
        expect(
          find.descendant(of: find.byType(SidebarWindowBar), matching: control),
          findsNothing,
        );
      }
      expect(
        tester.getRect(hide).right,
        lessThanOrEqualTo(tester.getRect(newNote).left),
      );
      expect(
        tester.getRect(newNote).bottom,
        lessThanOrEqualTo(tester.getRect(newNotebook).top),
      );
      Finder tooltip(String start) => find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip && (widget.message ?? '').startsWith(start),
      );
      String newNoteTip() => tester.widget<CapsuleButton>(newNote).tooltip;
      expect(newNoteTip(), isNot(startsWith('New note in')));
      expect(tooltip('New notebook'), findsOneWidget);

      await tester.tap(row(work));
      await tester.pumpAndSettle();
      expect(pageTitle(tester), 'Work');
      expect(newNoteTip(), startsWith('New note in Work  '));
    });

    testWidgets('the arrows walk the rows, unfold and step in and out, ↵ '
        'opens, and F2 names the notebook in place', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      final personal = goldenFolders.create('Personal')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final top = goldenFolders.tree.childrenOf(null);
      expect(top.map((folder) => folder.id), {personal.id, work.id});

      await tester.tap(row(top.first));
      await tester.pumpAndSettle();
      expect(pageTitle(tester), top.first.name);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter);
      expect(pageTitle(tester), top.last.name);
      await key(tester, LogicalKeyboardKey.arrowUp);
      await key(tester, LogicalKeyboardKey.enter);
      expect(pageTitle(tester), top.first.name);

      // Onto Work, whichever place it has.
      if (top.first.id != work.id) {
        await key(tester, LogicalKeyboardKey.arrowDown);
      }
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(goldenPrefs.openFolders, {work.id});
      expect(row(clients), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowRight);
      await key(tester, LogicalKeyboardKey.enter);
      expect(pageTitle(tester), 'Clients');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(goldenPrefs.openFolders, isEmpty);
      expect(row(clients), findsNothing);

      await key(tester, LogicalKeyboardKey.f2);
      final field = find.byKey(const ValueKey('notebook-name-field'));
      expect(tester.widget<TextField>(field).controller!.text, 'Work');
      await tester.enterText(field, 'Office');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.byId(work.id)!.name, 'Office');
      expect(find.text('Renamed to “Office”'), findsOneWidget);
      // The row named keeps the keys: ↵ opens it.
      await key(tester, LogicalKeyboardKey.enter);
      expect(pageTitle(tester), 'Office');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.byId(work.id)!.name, 'Work');

      // ⌘↵ (Ctrl+↵ elsewhere) opens a notebook in a tab behind, leaving
      // the page in front where it is.
      await tester.tap(row(personal));
      await tester.pumpAndSettle();
      expect(pageTitle(tester), 'Personal');
      // Onto Work.
      await key(
        tester,
        top.first.id == personal.id
            ? LogicalKeyboardKey.arrowDown
            : LogicalKeyboardKey.arrowUp,
      );
      final mod = AppPlatform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(mod);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(mod);
      await tester.pumpAndSettle();
      expect(pageTitle(tester), 'Personal');
      expect(
        tester
            .widget<NoteTabRow>(find.byType(NoteTabRow))
            .tabs
            .map((tab) => tab.title),
        contains('Work'),
      );

      // "Not in a notebook" is the last row the arrows reach, and ↵ opens it.
      await tester.tap(row(personal));
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await key(tester, LogicalKeyboardKey.arrowDown);
      }
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.byType(LooseNotesPage), findsOneWidget);
    });

    List<String> names(String? parentId) => [
      for (final folder in goldenFolders.tree.childrenOf(parentId)) folder.name,
    ];

    Finder said(String words) => find.descendant(
      of: find.byKey(const ValueKey('note-drop-label')),
      matching: find.text(words),
    );

    /// Presses on [folder]'s row and carries it off, then to [to].
    Future<TestGesture> carry(
      WidgetTester tester,
      Folder folder,
      Offset to,
    ) async {
      final drag = await tester.startGesture(
        tester.getCenter(row(folder)),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, 8));
      await tester.pump();
      await drag.moveTo(to);
      await tester.pump();
      return drag;
    }

    testWidgets('a notebook carried over the middle of a row goes inside it, '
        'saying so, with an Undo; over a notebook inside it, it is not '
        'allowed and says why', (tester) async {
      await pumpWindow(tester);
      final home = goldenFolders.create('Home')!;
      final trips = goldenFolders.create('Trips')!;
      final lisbon = goldenFolders.create('Lisbon', parentId: trips.id)!;
      goldenPrefs.setFolderOpen(trips.id, true);
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');

      var drag = await carry(tester, trips, tester.getCenter(row(lisbon)));
      expect(
        said('Lisbon is inside Trips, so Trips can’t go there'),
        findsOneWidget,
      );
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.byId(trips.id)!.parentId, isNull);
      expect(find.textContaining('Moved'), findsNothing);
      expect(pageTitle(tester), isNull, reason: 'no row was opened');

      drag = await carry(tester, trips, tester.getCenter(row(home)));
      expect(said('Move into Home'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.byId(trips.id)!.parentId, home.id);
      expect(find.text('Moved “Trips” into “Home”'), findsOneWidget);
      expect(goldenPrefs.openFolders, contains(home.id));
      expect(pageTitle(tester), isNull);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.byId(trips.id)!.parentId, isNull);
      expect(names(null), ['Home', 'Trips']);
    });

    testWidgets('near a row\'s edge a carried notebook goes between, on a '
        'line at the level the pointer picks, left for the top level; '
        'esc puts it down where it was', (tester) async {
      await pumpWindow(tester);
      final home = goldenFolders.create('Home')!;
      final ideas = goldenFolders.create('Ideas', parentId: home.id)!;
      goldenFolders.create('Reading');
      final work = goldenFolders.create('Work')!;
      goldenPrefs.setFolderOpen(home.id, true);
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final line = find.byKey(const ValueKey('notebook-level-line'));

      // Just under Ideas, far right: inside Home, after Ideas.
      final ideasRect = tester.getRect(row(ideas));
      var drag = await carry(
        tester,
        work,
        Offset(ideasRect.right - 20, ideasRect.bottom - 2),
      );
      expect(line, findsOneWidget);
      final deep = tester.getRect(line).left;
      // The same edge, far left: the top level, between Home and Reading.
      await drag.moveTo(Offset(ideasRect.left + 2, ideasRect.bottom - 2));
      await tester.pump();
      expect(tester.getRect(line).left, lessThan(deep));
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(null), ['Home', 'Work', 'Reading']);
      expect(find.text('Moved “Work”'), findsOneWidget);

      drag = await carry(
        tester,
        work,
        Offset(ideasRect.right - 20, ideasRect.bottom - 2),
      );
      await tester.pump();
      expect(line, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(line, findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(null), ['Home', 'Work', 'Reading']);
      expect(names(home.id), ['Ideas']);
    });

    testWidgets('the move keys reorder, nest and take out a notebook, say '
        'where it went, and ⌘Z takes the move back', (tester) async {
      await pumpWindow(tester);
      final home = goldenFolders.create('Home')!;
      final reading = goldenFolders.create('Reading')!;
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      await tester.tap(row(work));
      await tester.pumpAndSettle();
      final mac = AppPlatform.isMacOS;
      Future<void> move(LogicalKeyboardKey arrow) async {
        final held = mac
            ? [LogicalKeyboardKey.alt, LogicalKeyboardKey.meta]
            : [LogicalKeyboardKey.alt, LogicalKeyboardKey.shift];
        for (final each in held) {
          await tester.sendKeyDownEvent(each);
        }
        await tester.sendKeyEvent(arrow);
        for (final each in held.reversed) {
          await tester.sendKeyUpEvent(each);
        }
        await tester.pumpAndSettle();
      }

      await move(LogicalKeyboardKey.arrowUp);
      expect(names(null), ['Home', 'Work', 'Reading']);
      await move(LogicalKeyboardKey.arrowRight);
      expect(names(home.id), ['Work']);
      expect(find.text('Moved “Work” into “Home”'), findsOneWidget);
      expect(goldenPrefs.openFolders, contains(home.id));
      await move(LogicalKeyboardKey.arrowLeft);
      expect(names(null), ['Home', 'Work', 'Reading']);
      expect(find.text('Moved “Work” to the top level'), findsOneWidget);

      final mod = mac
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(mod);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(mod);
      await tester.pumpAndSettle();
      expect(names(home.id), ['Work']);
      expect(goldenFolders.tree.byId(reading.id)!.parentId, isNull);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a finger dragged across the tree carries nothing: only '
        'the mouse carries a notebook', (tester) async {
      await pumpWindow(tester);
      final home = goldenFolders.create('Home')!;
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final drag = await tester.startGesture(
        tester.getCenter(row(work)),
        kind: PointerDeviceKind.touch,
      );
      await drag.moveBy(const Offset(0, -8));
      await tester.pump();
      await drag.moveTo(tester.getCenter(row(home)));
      await tester.pump();
      expect(said('Move into Home'), findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.byId(work.id)!.parentId, isNull);
      expect(names(null), ['Home', 'Work']);
      expect(find.textContaining('Moved'), findsNothing);
    });

    testWidgets('a carried notebook let go where it already is moves '
        'nothing and says nothing; the middle half of a row takes it '
        'inside', (tester) async {
      await pumpWindow(tester);
      final home = goldenFolders.create('Home')!;
      goldenFolders.create('Reading');
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');

      final workRect = tester.getRect(row(work));
      var drag = await carry(
        tester,
        work,
        Offset(workRect.left + 2, workRect.top + 2),
      );
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(null), ['Home', 'Reading', 'Work']);
      expect(find.textContaining('Moved'), findsNothing);

      final homeRect = tester.getRect(row(home));
      drag = await carry(
        tester,
        work,
        Offset(homeRect.center.dx, homeRect.top + homeRect.height * 0.3),
      );
      expect(said('Move into Home'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(home.id), ['Work']);
    });

    testWidgets('held over a folded notebook a moment, a carried one '
        'unfolds it before it is let go; the move is announced', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpWindow(tester);
      final trips = goldenFolders.create('Trips')!;
      goldenFolders.create('Lisbon', parentId: trips.id);
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      expect(goldenPrefs.openFolders, isNot(contains(trips.id)));

      final drag = await carry(tester, work, tester.getCenter(row(trips)));
      await tester.pump(NotebookTree.unfoldAfter);
      await tester.pump();
      expect(goldenPrefs.openFolders, contains(trips.id));
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(trips.id), ['Lisbon', 'Work']);
      expect(
        tester.takeAnnouncements(),
        contains(isAccessibilityAnnouncement('Moved “Work” into “Trips”')),
      );
      semantics.dispose();
    });

    testWidgets('⌘Z takes a move back only while its toast shows', (
      tester,
    ) async {
      await pumpWindow(tester);
      final home = goldenFolders.create('Home')!;
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final drag = await carry(tester, work, tester.getCenter(row(home)));
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(home.id), ['Work']);
      Toast.debugTimeUp();
      await tester.pumpAndSettle();

      await tester.tap(row(home));
      await tester.pumpAndSettle();
      final mod = AppPlatform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(mod);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(mod);
      await tester.pumpAndSettle();
      expect(names(home.id), ['Work'], reason: 'the toast had gone');
    });

    testWidgets('a name that will not do says why under its field, which '
        'stays till a click away leaves it; a name stops at 64 characters', (
      tester,
    ) async {
      await pumpWindow(tester);
      goldenFolders.create('Work');
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final field = find.byKey(const ValueKey('notebook-name-field'));
      final refused = find.byKey(const ValueKey('notebook-name-refused'));

      await tapKey(tester, 'sidebar-new-notebook');
      await tester.enterText(field, 'work');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      expect(refused, findsOneWidget);
      expect(
        tester.widget<Text>(refused).data,
        'A notebook here already has that name',
      );
      await tester.enterText(field, 'works');
      await tester.pump();
      expect(refused, findsNothing, reason: 'typing clears it');
      await tester.enterText(field, 'work');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(refused, findsOneWidget);

      await tester.tapAt(const Offset(900, 450));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(goldenFolders.tree.folders, hasLength(1));

      await tapKey(tester, 'sidebar-new-notebook');
      await tester.enterText(field, 'a' * 80);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        goldenFolders.tree.folders.map((folder) => folder.name.length),
        contains(folderNameMax),
      );
    });

    testWidgets('Find shows only past ten notebooks, finds at any depth with '
        "each one's path, ↵ opens the first, and with no match offers a new "
        'one by that name', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final clients = goldenFolders.create('Clients', parentId: work.id)!;
      for (var i = 0; i < 8; i++) {
        goldenFolders.create('Trip $i');
      }
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final findField = find.byKey(const ValueKey('notebooks-find'));
      expect(goldenFolders.tree.folders, hasLength(NotebookTree.findPast));
      expect(findField, findsNothing);

      goldenFolders.create('Personal');
      await tester.pumpAndSettle();
      expect(findField, findsOneWidget);
      await tester.enterText(findField, 'cli');
      await tester.pumpAndSettle();
      expect(row(clients), findsOneWidget);
      expect(
        find.descendant(of: row(clients), matching: find.text('Work')),
        findsOneWidget,
        reason: 'its path',
      );
      expect(row(work), findsNothing);
      expect(inTree(find.text('Not in a notebook')), findsNothing);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(pageTitle(tester), 'Clients');
      expect(tester.widget<TextField>(findField).controller!.text, isEmpty);

      await tester.enterText(findField, 'Zebra');
      await tester.pumpAndSettle();
      expect(find.text('No notebook called “Zebra”'), findsOneWidget);
      await tapKey(tester, 'notebooks-find-new');
      final zebra = goldenFolders.tree.top.singleWhere(
        (folder) => folder.name == 'Zebra',
      );
      expect(pageTitle(tester), zebra.name);
    });

    testWidgets('Find offers a new notebook by the whole name typed, on up to '
        'two lines (KAP-1104)', (tester) async {
      await pumpWindow(tester);
      for (var i = 0; i <= NotebookTree.findPast; i++) {
        goldenFolders.create('Trip $i');
      }
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final field = find.byKey(const ValueKey('notebooks-find'));
      final offer = find.byKey(const ValueKey('notebooks-find-new'));

      await tester.enterText(field, 'Sample notebook for the whole year ahead');
      await tester.pumpAndSettle();
      expect(offeredName(tester, offer), (lines: 2, cut: false));

      await tester.enterText(field, 'WWWWW ' * 10);
      await tester.pumpAndSettle();
      expect(offeredName(tester, offer), (lines: 2, cut: true));
    });

    testWidgets('"Not in a notebook" counts and opens the notes in none, by '
        'time', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final call = goldenNotes.create(body: 'Call with Arjun');
      final dentist = goldenNotes.create(body: 'Dentist');
      goldenFolders.file([call.id], work.id);
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final loose = find.byKey(const ValueKey('notebooks-loose'));
      final looseCount = goldenNotes.notes
          .where(
            (note) =>
                !note.isDrawing && goldenFolders.tree.folderOf(note.id) == null,
          )
          .length;
      expect(
        find.descendant(of: loose, matching: find.text('$looseCount')),
        findsOneWidget,
      );

      await tapKey(tester, 'notebooks-loose');
      final page = find.byType(LooseNotesPage);
      expect(page, findsOneWidget);
      expect(
        tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs.single.title,
        'Not in a notebook',
      );
      expect(
        find.descendant(of: page, matching: find.text('Not in a notebook')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('notebook-page-meta')))
            .data,
        looseCount == 1 ? '1 note' : '$looseCount notes',
      );
      expect(
        find.descendant(of: page, matching: rowOf(dentist.id)),
        findsOneWidget,
      );
      expect(find.descendant(of: page, matching: rowOf(call.id)), findsNothing);
    });

    testWidgets("a row's ⋯ and the menu key open its menu", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final menu = find.byKey(const ValueKey('kapy-context-menu'));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(row(work)));
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
      await tapKey(tester, 'notebook-row-more-${work.id}');
      expect(menu, findsOneWidget);
      expect(find.text('Change cover…'), findsOneWidget);
      expect(find.text('Share…'), findsNothing);
      await key(tester, LogicalKeyboardKey.escape);
      expect(menu, findsNothing);

      await tester.tap(row(work));
      await tester.pumpAndSettle();
      await key(tester, LogicalKeyboardKey.contextMenu);
      expect(menu, findsOneWidget);
      await tapKey(tester, 'notebook-inside-${work.id}');
      expect(find.byKey(const ValueKey('notebook-name-field')), findsOneWidget);
    });
  });
}
