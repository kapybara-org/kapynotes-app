import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/hugged_text.dart';
import 'package:kapy_notes/ui/note_tabs.dart' show NoteTabRow;
import 'package:kapy_notes/ui/notebook_actions.dart';
import 'package:kapy_notes/ui/notebook_cover.dart';
import 'package:kapy_notes/ui/notebook_page.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'calendar/calendar_fakes.dart';
import 'golden_test.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  test('Change cover… opens beside the menu, as Move to… does', () {
    final cover = desktopNotebookActions(
      pinned: false,
      inside: true,
    ).expand((group) => group).singleWhere((action) => action.value == 'cover');
    expect(cover.label, 'Change cover…');
    expect(cover.submenu, isTrue);
  });

  testWidgets("a notebook's page makes only the rows in sight, under their "
      'headings, and makes the rest as they scroll in', (tester) async {
    final made = <String>[];
    Note note(int i) => Note(
      id: 'n$i',
      body: 'Note $i',
      createdAt: DateTime(2026, 11, 19),
      updatedAt: DateTime(2026, 11, 19),
    );
    final today = [for (var i = 0; i < 500; i++) note(i)];
    final tagged = [for (var i = 500; i < 1000; i++) note(i)];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: NotebookPageLayout.column(
            key: const ValueKey('page'),
            rows: const [Text('Trips')],
            notes: [
              (
                label: 'Today',
                detail: null,
                notes: today,
                day: DateTime(2026, 11, 19),
              ),
              (label: 'Travel', detail: null, notes: tagged, day: null),
            ],
            noteTile: (note, {clockOnly = false}) {
              made.add(note.id);
              return SizedBox(
                height: 32,
                child: Text('${note.id}${clockOnly ? ' at a time' : ''}'),
              );
            },
          ),
        ),
      ),
    );
    expect(find.text('Trips'), findsOneWidget);
    expect(find.byKey(const ValueKey('notebook-group-Today')), findsOneWidget);
    expect(find.text('n0 at a time'), findsOneWidget);
    expect(made.length, lessThan(40), reason: 'only the rows in sight');

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    while (position.pixels < position.maxScrollExtent) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('notebook-group-Travel')), findsNothing);
    expect(find.text('n999'), findsOneWidget, reason: 'not on a day: no time');
    final travel = find.byKey(const ValueKey('notebook-group-Travel'));
    while (travel.evaluate().isEmpty) {
      position.jumpTo(position.pixels - 300);
      await tester.pump();
    }
    expect(find.text('n499 at a time'), findsOneWidget);
    expect(find.text('n500'), findsOneWidget);
  });

  group('covers beside the rail (KAP-1008 step 9)', () {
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

    Future<void> rightClick(WidgetTester tester, Finder finder) async {
      await tester.tapAt(
        tester.getCenter(finder),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }

    Finder rowOf(String noteId) => find.byWidgetPredicate(
      (widget) => widget is NoteRow && widget.note.id == noteId,
    );

    Finder coverIn(Finder finder) => find.descendant(
      of: finder,
      matching: find.byKey(const ValueKey('note-mark-cover')),
    );

    NotebookLook? markOf(WidgetTester tester, Finder finder) =>
        switch (coverIn(finder).evaluate().toList()) {
          [final element] => (element.widget as NotebookMark).look,
          _ => null,
        };

    final menu = find.byKey(const ValueKey('kapy-context-menu'));
    final popover = find.byKey(const ValueKey('notebook-cover-popover'));

    testWidgets("a row's mark is its notebook's cover, and one in no notebook "
        "shows its kind; on the notebook's own page rows show their kind", (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.setLook(work.id, const NotebookLook('sage', kapy: 'peek'));
      final call = goldenNotes.create(body: 'Call with Arjun');
      final dentist = goldenNotes.create(body: 'Dentist');
      goldenFolders.file([call.id], work.id);
      await tester.pumpAndSettle();

      expect(rowOf(call.id), findsOneWidget);
      expect(
        markOf(tester, rowOf(call.id)),
        const NotebookLook('sage', kapy: 'peek'),
      );
      expect(coverIn(rowOf(dentist.id)), findsNothing);
      expect(
        find.descendant(
          of: rowOf(dentist.id),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is KapyIcon && widget.icon == KapyIcons.noteOutlined,
          ),
        ),
        findsOneWidget,
      );

      goldenFolders.setLook(work.id, const NotebookLook('navy'));
      await tester.pumpAndSettle();
      expect(markOf(tester, rowOf(call.id)), const NotebookLook('navy'));

      final onDay = find.byKey(ValueKey('day-page-note-${call.id}'));
      expect(onDay, findsOneWidget);
      expect(
        markOf(tester, onDay),
        const NotebookLook('navy'),
        reason: "the day's own page lists it with its cover too",
      );
      expect(
        coverIn(find.byKey(ValueKey('day-page-note-${dentist.id}'))),
        findsNothing,
      );

      goldenFolders.file([call.id], null);
      await tester.pumpAndSettle();
      expect(coverIn(rowOf(call.id)), findsNothing);
      goldenFolders.file([call.id], work.id);
      await tester.pumpAndSettle();

      await tapKey(tester, 'rail-notebooks');
      await tapKey(tester, 'notebook-row-${work.id}');
      final page = find.byKey(const ValueKey('notebook-page'));
      expect(
        find.descendant(of: page, matching: rowOf(call.id)),
        findsOneWidget,
      );
      expect(
        coverIn(find.descendant(of: page, matching: rowOf(call.id))),
        findsNothing,
      );
    });

    testWidgets("a notebook whose notes are all one level down lists them on "
        "its page, each with its notebook's cover and name, the path where "
        'two inside share a name, and never says it is empty', (tester) async {
      await pumpWindow(tester);
      final home = goldenFolders.create('Home')!;
      final trips = goldenFolders.create('Trips', parentId: home.id)!;
      final garden = goldenFolders.create('Garden', parentId: home.id)!;
      final tripPlans = goldenFolders.create('Plans', parentId: trips.id)!;
      final gardenPlans = goldenFolders.create('Plans', parentId: garden.id)!;
      goldenFolders
        ..setLook(trips.id, const NotebookLook('wheat', kapy: 'peek'))
        ..setLook(garden.id, const NotebookLook('moss'))
        ..setLook(tripPlans.id, const NotebookLook('sea'))
        ..setLook(gardenPlans.id, const NotebookLook('stone', pattern: 'grid'));
      final packing = goldenNotes.create(body: 'Packing list');
      final tomatoes = goldenNotes.create(body: 'Tomatoes');
      final ferry = goldenNotes.create(body: 'Ferry times');
      final beds = goldenNotes.create(body: 'Raised beds');
      goldenFolders
        ..file([packing.id], trips.id)
        ..file([tomatoes.id], garden.id)
        ..file([ferry.id], tripPlans.id)
        ..file([beds.id], gardenPlans.id);
      await tester.pumpAndSettle();

      await tapKey(tester, 'rail-notebooks');
      await tapKey(tester, 'notebook-row-${home.id}');
      final page = find.byKey(const ValueKey('notebook-page'));
      Finder onPage(String noteId) =>
          find.descendant(of: page, matching: rowOf(noteId));
      String? insideOf(String noteId) => switch (find
          .descendant(
            of: onPage(noteId),
            matching: find.byKey(const ValueKey('note-row-inside')),
          )
          .evaluate()
          .toList()) {
        [final element] => (element.widget as HuggedText).span.toPlainText(),
        _ => null,
      };

      expect(find.text('4 notes · 2 notebooks inside'), findsOneWidget);
      expect(find.byKey(const ValueKey('notebook-page-empty')), findsNothing);
      expect(find.text('Nothing here yet'), findsNothing);
      for (final (note, look, inside) in [
        (packing, const NotebookLook('wheat', kapy: 'peek'), 'Trips'),
        (tomatoes, const NotebookLook('moss'), 'Garden'),
        (ferry, const NotebookLook('sea'), 'Trips › Plans'),
        (beds, const NotebookLook('stone', pattern: 'grid'), 'Garden › Plans'),
      ]) {
        expect(onPage(note.id), findsOneWidget, reason: note.title);
        expect(markOf(tester, onPage(note.id)), look, reason: note.title);
        expect(insideOf(note.id), inside, reason: note.title);
      }

      await tapKey(tester, 'notebook-card-${trips.id}');
      expect(insideOf(packing.id), isNull, reason: 'one of its own');
      expect(coverIn(onPage(packing.id)), findsNothing);
      expect(
        insideOf(ferry.id),
        'Plans',
        reason: 'no other notebook inside Trips is called Plans',
      );

      await rightClick(tester, onPage(ferry.id));
      expect(menu, findsOneWidget, reason: 'its row has its own menu');
      expect(find.text('Move to notebook…'), findsOneWidget);
    });

    testWidgets('a notebook of a thousand notes, and the notes in none, scroll '
        'down their pages to every one, a screenful of rows at a time', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final filed = {
        for (var i = 0; i < 1000; i++) goldenNotes.create(body: 'Note $i').id,
      };
      goldenFolders.file(filed.toList(), work.id);
      final loose = {
        for (var i = 0; i < 1000; i++) goldenNotes.create(body: 'Loose $i').id,
      };
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');

      final page = find.byKey(const ValueKey('notebook-page'));
      final onPage = find.descendant(of: page, matching: find.byType(NoteRow));
      Future<void> walk(String row, Set<String> notes) async {
        await tapKey(tester, row);
        final seen = <String>{};
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(of: page, matching: find.byType(Scrollable))
                  .first,
            )
            .position;
        while (true) {
          final built = tester.widgetList<NoteRow>(onPage).toList();
          expect(built.length, lessThan(60), reason: 'at ${position.pixels}');
          seen.addAll([for (final each in built) each.note.id]);
          if (position.pixels >= position.maxScrollExtent) break;
          position.jumpTo(
            (position.pixels + position.viewportDimension).clamp(
              0,
              position.maxScrollExtent,
            ),
          );
          await tester.pump();
        }
        expect(seen.containsAll(notes), isTrue);
        expect(seen.difference(notes), isEmpty);
      }

      await walk('notebook-row-${work.id}', filed);
      await walk('notebooks-loose', loose);
    });

    testWidgets("a notebook further in is named by its path where it shares "
        "a name, in any case, with another inside or with the page's own", (
      tester,
    ) async {
      await pumpWindow(tester);
      final plans = goldenFolders.create('Plans')!;
      final trips = goldenFolders.create('Trips', parentId: plans.id)!;
      final again = goldenFolders.create('Plans', parentId: trips.id)!;
      final home = goldenFolders.create('Home')!;
      final work = goldenFolders.create('Work', parentId: home.id)!;
      final garden = goldenFolders.create('Garden', parentId: home.id)!;
      final ideas = goldenFolders.create('Ideas', parentId: work.id)!;
      final more = goldenFolders.create('ideas', parentId: garden.id)!;
      final ferry = goldenNotes.create(body: 'Ferry times');
      final pitch = goldenNotes.create(body: 'Pitch');
      final beds = goldenNotes.create(body: 'Raised beds');
      goldenFolders
        ..file([ferry.id], again.id)
        ..file([pitch.id], ideas.id)
        ..file([beds.id], more.id);
      await tester.pumpAndSettle();
      final page = find.byKey(const ValueKey('notebook-page'));
      String? insideOf(String noteId) => switch (find
          .descendant(
            of: find.descendant(of: page, matching: rowOf(noteId)),
            matching: find.byKey(const ValueKey('note-row-inside')),
          )
          .evaluate()
          .toList()) {
        [final element] => (element.widget as HuggedText).span.toPlainText(),
        _ => null,
      };

      await tapKey(tester, 'rail-notebooks');
      await tapKey(tester, 'notebook-row-${plans.id}');
      expect(insideOf(ferry.id), 'Trips › Plans', reason: "the page's name");

      await tapKey(tester, 'notebook-row-${home.id}');
      expect(insideOf(pitch.id), 'Work › Ideas');
      expect(insideOf(beds.id), 'Garden › ideas');
    });

    testWidgets("a notebook whose only note, further in, waits for a later "
        "day doesn't say it is empty", (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(1440, 900),
        brightness: Brightness.dark,
        withNote: false,
        withDays: true,
      );
      final home = goldenFolders.create('Home')!;
      final trips = goldenFolders.create('Trips', parentId: home.id)!;
      final ferry = goldenNotes.create(body: 'Ferry times');
      goldenFolders.file([ferry.id], trips.id);
      goldenDays.setDay(ferry.id, DateTime(2026, 9, 5));
      await tester.pumpAndSettle();

      await tapKey(tester, 'rail-notebooks');
      await tapKey(tester, 'notebook-row-${home.id}');
      final page = find.byKey(const ValueKey('notebook-page'));
      expect(page, findsOneWidget);
      expect(
        find.descendant(of: page, matching: rowOf(ferry.id)),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('notebook-page-empty')), findsNothing);
      expect(find.text('Nothing here yet'), findsNothing);
    });

    testWidgets("a tab wears the cover of the notebook it shows or its note "
        "is in, and a note in none keeps its kind", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.setLook(work.id, const NotebookLook('rose'));
      final call = goldenNotes.create(body: 'Call with Arjun');
      final dentist = goldenNotes.create(body: 'Dentist');
      goldenFolders.file([call.id], work.id);
      await tester.pumpAndSettle();

      List<NotebookLook?> covers() => [
        for (final tab
            in tester.widget<NoteTabRow>(find.byType(NoteTabRow)).tabs)
          tab.cover,
      ];

      await tester.tap(rowOf(call.id));
      await tester.pumpAndSettle();
      expect(covers(), [const NotebookLook('rose')]);
      expect(find.byKey(const ValueKey('tab-cover')), findsOneWidget);

      await tester.tap(rowOf(dentist.id));
      await tester.pumpAndSettle();
      expect(covers(), [const NotebookLook('rose'), null]);
      expect(find.byKey(const ValueKey('tab-cover')), findsOneWidget);

      await tapKey(tester, 'rail-notebooks');
      await tapKey(tester, 'notebook-row-${work.id}');
      expect(covers().last, const NotebookLook('rose'));

      await tapKey(tester, 'notebooks-loose');
      expect(covers().last, isNull);
    });

    testWidgets('a pinned notebook leads the pins as a tile with its cover; '
        'it opens its page, its menu is the notebook\'s, and two with one '
        'name say where each is', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final home = goldenFolders.create('Home')!;
      final trips = goldenFolders.create('Trips', parentId: work.id)!;
      final trips2 = goldenFolders.create('Trips', parentId: home.id)!;
      goldenFolders.setLook(work.id, const NotebookLook('wheat'));
      final call = goldenNotes.create(body: 'Call with Arjun');
      goldenFolders.file([call.id], work.id);
      goldenNotes.togglePinned(call.id);
      await tester.pumpAndSettle();
      final pins = find.byKey(const ValueKey('sidebar-pins'));
      expect(find.byKey(ValueKey('notebook-pin-${work.id}')), findsNothing);
      expect(
        markOf(tester, find.descendant(of: pins, matching: rowOf(call.id))),
        const NotebookLook('wheat'),
        reason: "a pinned note wears its notebook's cover too",
      );

      await tapKey(tester, 'rail-notebooks');
      await rightClick(tester, find.byKey(ValueKey('notebook-row-${work.id}')));
      await tapKey(tester, 'notebook-pin-${work.id}');
      expect(goldenFolders.tree.byId(work.id)!.pinned, isTrue);
      await tapKey(tester, 'rail-notes');
      final tile = find.byKey(ValueKey('notebook-pin-${work.id}'));
      expect(tile, findsOneWidget);
      expect(
        tester.getTopLeft(tile).dy,
        lessThanOrEqualTo(
          tester
              .getTopLeft(find.descendant(of: pins, matching: rowOf(call.id)))
              .dy,
        ),
        reason: 'notebooks lead the pins',
      );
      expect(
        find.descendant(of: tile, matching: find.byType(NotebookMark)),
        findsOneWidget,
      );

      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('notebook-page-title')))
            .data,
        'Work',
      );

      await rightClick(tester, tile);
      expect(menu, findsOneWidget);
      expect(find.text('Unpin'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      goldenFolders
        ..setPinned(trips.id, pinned: true)
        ..setPinned(trips2.id, pinned: true);
      await tester.pumpAndSettle();
      final first = find.byKey(ValueKey('notebook-pin-${trips.id}'));
      final second = find.byKey(ValueKey('notebook-pin-${trips2.id}'));
      expect(
        find.descendant(of: first, matching: find.text('Work')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: second, matching: find.text('Home')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.text('Work')),
        findsOneWidget,
        reason: 'only its name, which no other pin shares',
      );
    });

    testWidgets('Change cover… opens beside the menu: each colour, pattern '
        'and Kapy sets the cover as it is clicked, esc comes back to the '
        'menu, Done closes both, and Undo puts the old cover back', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.setLook(work.id, const NotebookLook('slate'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      final row = find.byKey(ValueKey('notebook-row-${work.id}'));
      await rightClick(tester, row);
      // The menu readies the Kapy drawings while it is open.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      final menuAt = tester.getRect(menu);
      await tapKey(tester, 'notebook-cover-${work.id}');
      expect(popover, findsOneWidget);
      expect(tester.getRect(menu), menuAt, reason: 'the menu stays');
      expect(
        tester.getRect(popover).left >= menuAt.right ||
            tester.getRect(popover).right <= menuAt.left,
        isTrue,
        reason: 'it opens beside the menu',
      );
      for (final label in ['Cover', 'Colour', 'Pattern', 'Kapy']) {
        expect(
          find.descendant(of: popover, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(find.textContaining('photo'), findsNothing);

      for (final kapy in notebookKapys) {
        final drawn = find.descendant(
          of: find.byKey(ValueKey('cover-picture-$kapy')),
          matching: find.byType(RawImage),
        );
        expect(drawn, findsOneWidget);
        expect(
          tester.widget<RawImage>(drawn).image,
          isNotNull,
          reason: '$kapy is drawn as the popover opens, not left plain',
        );
      }

      await tapKey(tester, 'cover-colour-sage');
      expect(
        goldenFolders.tree.byId(work.id)!.look,
        const NotebookLook('sage'),
      );
      await tapKey(tester, 'cover-picture-dots');
      expect(
        goldenFolders.tree.byId(work.id)!.look,
        const NotebookLook('sage', pattern: 'dots'),
      );
      await tapKey(tester, 'cover-colour-rose');
      expect(
        goldenFolders.tree.byId(work.id)!.look,
        const NotebookLook('rose', pattern: 'dots'),
        reason: 'a colour keeps the pattern',
      );
      await tapKey(tester, 'cover-picture-sleeping');
      expect(
        goldenFolders.tree.byId(work.id)!.look,
        const NotebookLook('rose', kapy: 'sleeping'),
      );
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey('cover-picture-sleeping')),
        ),
        isSemantics(isSelected: true, isButton: true, label: 'Kapy sleeping'),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(popover, findsNothing);
      expect(menu, findsOneWidget, reason: 'esc comes back to the menu');
      expect(find.text('New cover for “Work”'), findsOneWidget);

      await tapKey(tester, 'notebook-cover-${work.id}');
      await tapKey(tester, 'cover-picture-plain');
      await tapKey(tester, 'notebook-cover-done');
      expect(popover, findsNothing);
      expect(menu, findsNothing);
      expect(
        goldenFolders.tree.byId(work.id)!.look,
        const NotebookLook('rose'),
      );
      await tester.tap(find.text('Undo').last);
      await tester.pumpAndSettle();
      expect(
        goldenFolders.tree.byId(work.id)!.look,
        const NotebookLook('rose', kapy: 'sleeping'),
      );

      await rightClick(tester, row);
      await tapKey(tester, 'notebook-cover-${work.id}');
      await tapKey(tester, 'notebook-cover-done');
      expect(
        find.text('New cover for “Work”'),
        findsNothing,
        reason: 'nothing changed, so nothing is said',
      );
    });

    testWidgets('the keyboard walks the swatches and picks one', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.setLook(work.id, const NotebookLook('slate'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      await rightClick(tester, find.byKey(ValueKey('notebook-row-${work.id}')));
      await tapKey(tester, 'notebook-cover-${work.id}');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        goldenFolders.tree.byId(work.id)!.look,
        isNot(const NotebookLook('slate')),
      );
    });

    testWidgets('the card a carried note or notebook follows the pointer with '
        'wears its cover; a note in no notebook keeps its kind', (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.setLook(work.id, const NotebookLook('moss'));
      final call = goldenNotes.create(body: 'Call with Arjun');
      final dentist = goldenNotes.create(body: 'Dentist');
      goldenFolders.file([call.id], work.id);
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('note-drag-cover'));

      Future<TestGesture> grab(Finder finder) async {
        final drag = await tester.startGesture(
          tester.getCenter(finder),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(12, 8));
        await tester.pump();
        await drag.moveBy(const Offset(40, 20));
        await tester.pump();
        return drag;
      }

      Future<void> letGo(TestGesture drag) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
      }

      var drag = await grab(rowOf(call.id));
      expect(card, findsOneWidget);
      expect(
        tester
            .widget<NotebookMark>(
              find.descendant(of: card, matching: find.byType(NotebookMark)),
            )
            .look,
        const NotebookLook('moss'),
      );
      await letGo(drag);

      drag = await grab(rowOf(dentist.id));
      expect(card, findsNothing);
      await letGo(drag);

      await tapKey(tester, 'rail-notebooks');
      drag = await grab(find.byKey(ValueKey('notebook-row-${work.id}')));
      expect(card, findsOneWidget);
      await letGo(drag);
    });

    testWidgets("a note let go on a pinned notebook's tile is filed into "
        'it; the tile leads the pinned notes in reading order', (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.setPinned(work.id, pinned: true);
      final call = goldenNotes.create(body: 'Call with Arjun');
      goldenNotes.togglePinned(call.id);
      final dentist = goldenNotes.create(body: 'Dentist');
      await tester.pumpAndSettle();
      final pins = find.byKey(const ValueKey('sidebar-pins'));
      final tile = find.byKey(ValueKey('notebook-pin-${work.id}'));
      final pinnedNote = find.descendant(of: pins, matching: rowOf(call.id));
      final a = tester.getRect(tile);
      final b = tester.getRect(pinnedNote);
      expect(
        a.top < b.top || (a.top == b.top && a.left < b.left),
        isTrue,
        reason: 'notebooks lead the pins: $a before $b',
      );

      final drag = await tester.startGesture(
        tester.getCenter(rowOf(dentist.id)),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(12, 8));
      await tester.pump();
      await drag.moveTo(tester.getCenter(tile));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(goldenFolders.tree.folderOf(dentist.id), work.id);
    });

    testWidgets("a pinned tab wears its pin, not its notebook's cover", (
      tester,
    ) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      goldenFolders.setLook(work.id, const NotebookLook('rose'));
      final call = goldenNotes.create(body: 'Call with Arjun');
      goldenFolders.file([call.id], work.id);
      await tester.pumpAndSettle();
      await tester.tap(rowOf(call.id));
      await tester.pumpAndSettle();
      final tabCover = find.byKey(const ValueKey('tab-cover'));
      expect(tabCover, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.text('Call with Arjun'),
        ),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep tab on every day'));
      await tester.pumpAndSettle();
      expect(tabCover, findsNothing);
      expect(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is KapyIcon && widget.icon == KapyIcons.pinOutlined,
          ),
        ),
        findsWidgets,
      );
    });

    testWidgets("Move… lists each notebook with its cover", (tester) async {
      await pumpWindow(tester);
      final work = goldenFolders.create('Work')!;
      final home = goldenFolders.create('Home')!;
      goldenFolders.setLook(home.id, const NotebookLook('moss'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'rail-notebooks');
      await rightClick(tester, find.byKey(ValueKey('notebook-row-${work.id}')));
      await tapKey(tester, 'notebook-move-${work.id}');
      final pick = find.byKey(ValueKey('folder-pick-${home.id}'));
      expect(
        tester
            .widget<NotebookMark>(
              find.descendant(of: pick, matching: find.byType(NotebookMark)),
            )
            .look,
        const NotebookLook('moss'),
      );
      expect(
        find.descendant(
          of: pick,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is KapyIcon && widget.icon == KapyIcons.folderOutlined,
          ),
        ),
        findsNothing,
      );
      expect(find.byType(NotebookPage), findsNothing);
    });
  });

  testWidgets('a cover name fills its first line, and a tooltip only when '
      'two lines still cut it', (tester) async {
    const sample = 'Sample notebook long name';
    const huge =
        'A notebook whose name still will not fit two short cover lines';
    final folders = FolderStore(MemoryLocalStore());
    addTearDown(folders.dispose);
    final named = folders.create(sample)!;
    final cut = folders.create(huge)!;
    final work = folders.create('Work')!;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: NotebooksRootPage(
            tree: folders.tree,
            notes: const [],
            onOpen: (_, {required bool behind}) {},
            onMenu: (_, _, _) {},
            onNewTop: () {},
            onFile: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pump();

    final title = tester.widget<Text>(
      find.byKey(const ValueKey('notebook-page-title')),
    );
    expect(title.data, 'Notebooks');
    expect(title.maxLines, isNull);

    Finder coverOf(String id) => find.byKey(ValueKey('notebook-cover-$id'));

    /// The name's lines, never the count beside or under them.
    Finder namesOf(String id) => find.descendant(
      of: coverOf(id),
      matching: find.byWidgetPredicate(
        (widget) => widget is Text && widget.data != null && widget.data != '0',
      ),
    );

    // The sample fills the cover before it breaks, so "notebook" is on the
    // first line, that line is the cover's width, and the count sits under it.
    final sampleNames = namesOf(named.id);
    final sampleTexts = tester.widgetList<Text>(sampleNames).toList();
    expect(sampleTexts.length, inInclusiveRange(1, 2));
    expect(
      sampleTexts.first.overflow,
      isNot(TextOverflow.ellipsis),
      reason: 'only a cut last line ends in an ellipsis',
    );
    final first = tester.renderObject<RenderParagraph>(sampleNames.first);
    final plain = first.text.toPlainText();
    final painter = TextPainter(
      text: first.text,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: first.size.width);
    final line = painter.getLineBoundary(const TextPosition(offset: 0));
    painter.dispose();
    expect(
      plain.substring(line.start, line.end),
      contains('notebook'),
      reason: 'the first line fills before it breaks',
    );
    expect(
      first.size.width,
      greaterThan(110),
      reason: 'the first line takes the cover, not the room beside the count',
    );
    final sampleCount = tester.getRect(
      find.descendant(of: coverOf(named.id), matching: find.text('0')),
    );
    expect(
      sampleCount.top,
      greaterThan(tester.getRect(sampleNames.first).top + 4),
      reason: 'the count sits on the last line, under the first',
    );
    expect(find.byTooltip(sample), findsNothing);
    expect(find.byTooltip('Work'), findsNothing);
    expect(tester.widget<Text>(namesOf(work.id)).maxLines, 1);

    expect(find.byTooltip(huge), findsOneWidget);
    final hugeTexts = tester.widgetList<Text>(namesOf(cut.id)).toList();
    expect(hugeTexts.length, inInclusiveRange(1, 2));
    expect(hugeTexts.last.overflow, TextOverflow.ellipsis);
    if (hugeTexts.length > 1) {
      expect(hugeTexts.first.overflow, isNot(TextOverflow.ellipsis));
    }
    expect(
      tester
          .getRect(
            find.descendant(of: coverOf(cut.id), matching: find.text('0')),
          )
          .top,
      greaterThan(tester.getRect(namesOf(cut.id).first).top + 4),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a cover name the count cuts still shows the whole name', (
    tester,
  ) async {
    // Two lines at the cover's own width hold this. The count sits on the
    // last line and cuts it, so the name still ends in an ellipsis.
    const name = 'Notes from the Lisbon spring trip';
    final folders = FolderStore(MemoryLocalStore());
    addTearDown(folders.dispose);
    final cut = folders.create(name)!;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: NotebooksRootPage(
            tree: folders.tree,
            notes: const [],
            onOpen: (_, {required bool behind}) {},
            onMenu: (_, _, _) {},
            onNewTop: () {},
            onFile: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pump();

    final names = find.descendant(
      of: find.byKey(ValueKey('notebook-cover-${cut.id}')),
      matching: find.byWidgetPredicate(
        (widget) => widget is Text && widget.data != null && widget.data != '0',
      ),
    );
    final lines = tester.renderObjectList<RenderParagraph>(names).toList();
    expect(lines.length, 2);
    expect(
      lines.last.didExceedMaxLines,
      isTrue,
      reason: 'the count cuts the last line',
    );
    final painter = TextPainter(
      text: TextSpan(text: name, style: lines.first.text.style),
      textDirection: TextDirection.ltr,
      maxLines: 2,
    )..layout(maxWidth: NotebooksRootPage.cover);
    expect(
      painter.didExceedMaxLines,
      isFalse,
      reason: 'two full lines at the cover still hold the name',
    );
    painter.dispose();
    expect(find.byTooltip(name), findsOneWidget);
  });
}
