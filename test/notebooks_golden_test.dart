import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        kLongPressTimeout,
        kPrimaryMouseButton,
        kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'golden_test.dart';
import 'test_fonts.dart';

/// KAP-1008 on a computer, steps 5 to 9: the tree beside the rail, a
/// notebook's page and the Notebooks page, filing by drag, nesting by
/// carrying, and covers on rows, pins, tabs and the cover picker; then the
/// same on a tablet, carried by a finger's hold. Every
/// cover is set, as one left to a notebook's random id would change from
/// one render to the next.
void main() {
  setUpAll(loadTestFonts);

  const looks = {
    'Work': NotebookLook('sage', pattern: 'dots'),
    'Clients': NotebookLook('slate'),
    'Acme': NotebookLook('peach', pattern: 'stripes'),
    'Product': NotebookLook('lilac'),
    'Home': NotebookLook('rose'),
    'Trips': NotebookLook('wheat', kapy: 'peek'),
    'Lisbon': NotebookLook('sea'),
    'Kyoto': NotebookLook('stone', pattern: 'grid'),
    'Ideas': NotebookLook('moss'),
    'Reading': NotebookLook('navy'),
    'Journal': NotebookLook('wheat', kapy: 'sleeping'),
  };

  /// The boards' notebooks and notes, Home and Trips open, Trips and Work
  /// pinned with Lisbon trip, and a second Ideas under Work beside Home's,
  /// pinned too, so the pins tell them apart.
  Future<Map<String, Folder>> seed(
    WidgetTester tester, {
    required Brightness brightness,
    Size size = const Size(1440, 900),
    bool tree = true,
    TargetPlatform? platform,
  }) async {
    await pumpForGolden(
      tester,
      size: size,
      brightness: brightness,
      platform: platform,
      withNote: false,
    );
    final folders = goldenFolders;
    final made = <String, Folder>{};
    // Each step a moment after the last, so the notes and the pins always
    // list in one order.
    Folder make(String key, String name, [String? parent]) {
      goldenMomentLater();
      final folder = folders.create(name, parentId: made[parent]?.id)!;
      folders.setLook(folder.id, looks[name]!);
      return made[key] = folder;
    }

    make('work', 'Work');
    make('clients', 'Clients', 'work');
    make('acme', 'Acme', 'clients');
    make('product', 'Product', 'work');
    make('workIdeas', 'Ideas', 'work');
    make('home', 'Home');
    make('trips', 'Trips', 'home');
    make('lisbon', 'Lisbon', 'trips');
    make('kyoto', 'Kyoto', 'trips');
    make('homeIdeas', 'Ideas', 'home');
    make('reading', 'Reading');
    make('journal', 'Journal');
    for (final (body, key, pinned) in [
      ('Lisbon trip\nFour nights in Alfama', 'lisbon', true),
      ('Packing list\nPassports, adapters', 'trips', false),
      ('Train times\nPorto to Lisbon at 9:52', 'trips', false),
      ('Quote for the deck\n40 seats', 'work', false),
      ('Acme kickoff\nAgenda for Monday', 'acme', false),
      ('Book ideas\nPiranesi, The Overstory', 'reading', false),
      ('Morning pages\nSlept badly, but the walk helped', null, false),
      ('Dentist\nThursday 4pm', null, false),
    ]) {
      goldenMomentLater();
      final note = goldenNotes.create(body: body);
      if (key != null) folders.file([note.id], made[key]!.id);
      if (pinned) goldenNotes.togglePinned(note.id);
    }
    for (final key in ['trips', 'work', 'homeIdeas', 'workIdeas']) {
      goldenMomentLater();
      folders.setPinned(made[key]!.id, pinned: true);
    }
    goldenPrefs
      ..setFolderOpen(made['home']!.id, true)
      ..setFolderOpen(made['trips']!.id, true)
      ..addNotesShown = false;
    await tester.pumpAndSettle();
    if (tree) await tap(tester, find.byKey(const ValueKey('rail-notebooks')));
    return made;
  }

  Finder row(Folder folder) =>
      find.byKey(ValueKey('notebook-row-${folder.id}'));

  Finder noteRow(String title) => find.byWidgetPredicate(
    (widget) => widget is NoteRow && widget.note.title == title,
  );

  Future<void> matches(String name) => expectLater(
    find.byType(KapyNotesApp),
    matchesGoldenFile('goldens/$name.png'),
  );

  /// Decodes the Kapy drawings on screen, so a cover never shows plain
  /// because it was drawn before its picture was ready.
  Future<void> drawKapys(WidgetTester tester) async {
    await tester.runAsync(
      () => Future.wait([
        for (final image in tester.widgetList<Image>(find.byType(Image)))
          precacheImage(image.image, tester.element(find.byWidget(image))),
      ]),
    );
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    final tone = brightness.name;

    // A notebook's page from the tree: its path, cover and count, the
    // notebooks inside as cards, its notes by kind; Lisbon trip and Trips
    // open in tabs with their covers.
    testWidgets('desktop $tone notebooks, a notebook\'s page', (tester) async {
      final made = await seed(tester, brightness: brightness, tree: false);
      await tap(tester, noteRow('Lisbon trip').last);
      await tap(tester, find.byKey(const ValueKey('rail-notebooks')));
      await tap(tester, row(made['trips']!));
      await drawKapys(tester);
      await matches('desktop_${tone}_notebook_page');
    });

    // The Notebooks page: every top notebook as a cover.
    testWidgets('desktop $tone notebooks, the Notebooks page', (tester) async {
      await seed(tester, brightness: brightness);
      await tap(tester, find.byKey(const ValueKey('sidebar-space-title')));
      await drawKapys(tester);
      await matches('desktop_${tone}_notebooks_root');
    });

    // The notes list with every note's cover for its mark, one in no
    // notebook with its kind, and the pins: notebooks first, the two
    // Ideas told apart by where each is.
    testWidgets('desktop $tone notebooks, covers on the list and the pins', (
      tester,
    ) async {
      await seed(tester, brightness: brightness, tree: false);
      await tap(tester, noteRow('Quote for the deck').last);
      await drawKapys(tester);
      await matches('desktop_${tone}_notebook_covers');
    });

    // Change cover… beside the menu, its Kapy drawings drawn.
    testWidgets('desktop $tone notebooks, Change cover', (tester) async {
      final made = await seed(tester, brightness: brightness);
      await rightClick(tester, row(made['home']!));
      await tap(
        tester,
        find.byKey(ValueKey('notebook-cover-${made['home']!.id}')),
      );
      await drawKapys(tester);
      await matches('desktop_${tone}_notebook_cover_picker');
    });
  }

  // A row under the pointer with + and ⋯ in its count's place, and its menu.
  testWidgets('desktop dark notebooks, a row\'s hover and menu', (
    tester,
  ) async {
    final made = await seed(tester, brightness: Brightness.dark);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(row(made['work']!)));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    await tap(
      tester,
      find.byKey(ValueKey('notebook-row-more-${made['work']!.id}')),
    );
    await matches('desktop_dark_notebook_menu');
  });

  // New notebook inside Home, named in place in the tree.
  testWidgets('desktop light notebooks, naming in place', (tester) async {
    final made = await seed(tester, brightness: Brightness.light);
    await rightClick(tester, row(made['home']!));
    await tap(
      tester,
      find.byKey(ValueKey('notebook-inside-${made['home']!.id}')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('notebook-name-field')),
      'Garden',
    );
    await tester.pumpAndSettle();
    await matches('desktop_light_notebook_naming');
  });

  // A notebook with nothing in it yet.
  testWidgets('desktop dark notebooks, an empty notebook', (tester) async {
    final made = await seed(tester, brightness: Brightness.dark);
    await tap(tester, row(made['journal']!));
    await matches('desktop_dark_notebook_empty');
  });

  // "Not in a notebook": the notes in none, by time.
  testWidgets('desktop light notebooks, Not in a notebook', (tester) async {
    await seed(tester, brightness: Brightness.light);
    await tap(tester, find.byKey(const ValueKey('notebooks-loose')));
    await matches('desktop_light_notebooks_loose');
  });

  // A note carried from the list onto Kyoto: the row ringed, and the label
  // under the card saying where it goes.
  testWidgets('desktop dark notebooks, a note carried onto a notebook', (
    tester,
  ) async {
    final made = await seed(tester, brightness: Brightness.dark);
    await tap(tester, row(made['trips']!));
    final drag = await tester.startGesture(
      tester.getCenter(noteRow('Packing list').last),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await drag.moveBy(const Offset(12, 2));
    await tester.pump();
    await drag.moveTo(tester.getCenter(row(made['kyoto']!)));
    await tester.pump(const Duration(milliseconds: 100));
    await drawKapys(tester);
    await matches('desktop_dark_notebook_note_drop');
    await drag.up();
    await tester.pumpAndSettle();
  });

  // Reading carried between Home's notebooks: the line at the level the
  // pointer picks, the carried row faded.
  testWidgets('desktop light notebooks, a notebook carried between two', (
    tester,
  ) async {
    final made = await seed(tester, brightness: Brightness.light);
    final drag = await tester.startGesture(
      tester.getCenter(row(made['reading']!)),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(0, 8));
    await tester.pump();
    final kyoto = tester.getRect(row(made['kyoto']!));
    await drag.moveTo(Offset(kyoto.right - 20, kyoto.bottom - 2));
    await tester.pump();
    await drawKapys(tester);
    await matches('desktop_light_notebook_level_line');
    await drag.up();
    await tester.pumpAndSettle();
  });

  // Trips carried over Lisbon, inside it: the pointer refuses and the label
  // says why.
  testWidgets('desktop light notebooks, a notebook refused', (tester) async {
    final made = await seed(tester, brightness: Brightness.light);
    final drag = await tester.startGesture(
      tester.getCenter(row(made['trips']!)),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(0, 8));
    await tester.pump();
    await drag.moveTo(tester.getCenter(row(made['lisbon']!)));
    await tester.pump();
    expect(
      find.text('Lisbon is inside Trips, so Trips can’t go there'),
      findsOneWidget,
    );
    await drawKapys(tester);
    await matches('desktop_light_notebook_refused');
    await drag.up();
    await tester.pumpAndSettle();
  });

  // What the move says, with Undo: Reading carried into Home.
  testWidgets('desktop dark notebooks, a notebook moved inside another', (
    tester,
  ) async {
    final made = await seed(tester, brightness: Brightness.dark);
    final drag = await tester.startGesture(
      tester.getCenter(row(made['reading']!)),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(0, 8));
    await tester.pump();
    await drag.moveTo(tester.getCenter(row(made['home']!)));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('Moved “Reading” into “Home”'), findsOneWidget);
    await drawKapys(tester);
    await matches('desktop_dark_notebook_moved');
  });

  // The smallest window: Work's page, its margins narrowed.
  testWidgets('desktop light notebooks, the smallest window', (tester) async {
    final made = await seed(
      tester,
      brightness: Brightness.light,
      size: const Size(400, 520),
    );
    final work = row(made['work']!);
    if (work.evaluate().isEmpty) {
      await tap(tester, find.byKey(const ValueKey('rail-notebooks')));
    }
    await tap(tester, work);
    await matches('desktop_light_notebook_page_smallest');
  });

  // The largest text: Trips' page at 2×.
  testWidgets('desktop dark notebooks, the largest text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final made = await seed(tester, brightness: Brightness.dark);
    await tap(tester, row(made['trips']!));
    await drawKapys(tester);
    await matches('desktop_dark_notebook_page_largest_text');
  });

  /// A full-screen iPad on its side, its notebooks' tree open.
  Future<Map<String, Folder>> seedTablet(
    WidgetTester tester, {
    required Brightness brightness,
  }) async {
    final made = await seed(
      tester,
      brightness: brightness,
      size: const Size(1180, 820),
      platform: TargetPlatform.iOS,
      tree: false,
    );
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) await tap(tester, back);
    await tap(tester, find.byKey(const ValueKey('rail-notebooks')));
    return made;
  }

  /// A finger held on [finder] till it takes it up.
  Future<TestGesture> hold(WidgetTester tester, Finder finder) async {
    final finger = await tester.startGesture(
      tester.getCenter(finder),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    return finger;
  }

  // A tablet's notebook's page beside the tree, its rows 44 tall.
  testWidgets('tablet dark notebooks, a notebook\'s page', (tester) async {
    final made = await seedTablet(tester, brightness: Brightness.dark);
    await tap(tester, row(made['trips']!));
    await drawKapys(tester);
    await matches('tablet_dark_notebook_page');
  });

  // A tablet's Notebooks page: every top notebook as a cover.
  testWidgets('tablet light notebooks, the Notebooks page', (tester) async {
    await seedTablet(tester, brightness: Brightness.light);
    await tap(tester, find.byKey(const ValueKey('sidebar-space-title')));
    await drawKapys(tester);
    await matches('tablet_light_notebooks_root');
  });

  // Reading held and carried between Home's notebooks by a finger: the line
  // at the level it picks.
  testWidgets('tablet light notebooks, a notebook carried by a finger', (
    tester,
  ) async {
    final made = await seedTablet(tester, brightness: Brightness.light);
    final finger = await hold(tester, row(made['reading']!));
    await finger.moveBy(const Offset(0, 14));
    await tester.pump();
    final kyoto = tester.getRect(row(made['kyoto']!));
    await finger.moveTo(Offset(kyoto.right - 20, kyoto.bottom - 2));
    await tester.pump();
    await drawKapys(tester);
    await matches('tablet_light_notebook_level_line');
    await finger.up();
    await tester.pumpAndSettle();
  });

  // A note held on Trips' page and let go where it was: its actions.
  testWidgets('tablet light notebooks, a note\'s actions from a hold', (
    tester,
  ) async {
    final made = await seedTablet(tester, brightness: Brightness.light);
    await tap(tester, row(made['trips']!));
    final finger = await hold(tester, noteRow('Packing list').last);
    await finger.up();
    await tester.pumpAndSettle();
    await drawKapys(tester);
    await matches('tablet_light_note_hold_actions');
  });
}

Future<void> tap(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  await tester.tap(finder);
  if (settle) await tester.pumpAndSettle();
}

Future<void> rightClick(WidgetTester tester, Finder finder) async {
  await tester.tapAt(
    tester.getCenter(finder),
    buttons: kSecondaryButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}
