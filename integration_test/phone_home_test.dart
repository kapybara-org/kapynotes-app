// The phone's Notes home on a real phone: the whole app over notes kept in
// memory, written over three days, so the list and its cards are the same on
// every run.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_home_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The list comes a day at a time (#203): Today, Yesterday, then the older
// day, each row under its own day with its time, or with its weekday under a
// day before today's (15O3-0), and a tagged row with its dots before it. Home
// is the timeline's rail, which gives only this week its own day headings and
// folds earlier weeks into cards: the list opens every card, and the test
// reads the days as the rail names them, on a clock fixed at a Tuesday.
// Pinned (KAP-302) is a row of cards over the days, with View all and its
// count, which opens every pinned note as rows;
// Back returns to Notes: the page's arrow and a swipe in from the left edge
// on both phones, and Android's system back. Folders lists only folders, and
// a folder's Add notes is a sheet of the notes in no folder (KAP-342). Each
// state is taken light and dark, and the list again at 2× text, as
// screenshots in build/screenshots.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/recaps/recap_rail.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';
import '../test/support/ask_bar.dart';
import 'sharing_support.dart' show pumpUntil, shown;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-home-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  // A Tuesday in the middle of a month, so which days the rail names, and
  // which sit under a week's or a month's card, never depends on the day the
  // test runs: Yesterday is this week's and the older day is a Saturday of
  // the week before.
  final today = DateTime(2026, 11, 17, 12);
  final older = DateTime(today.year, today.month, today.day - 3);
  late LayoutPrefs prefs;

  Future<void> launch(
    WidgetTester tester, {
    bool folders = false,
    bool renewalInAcme = false,
    List<String> unfiled = const [],
  }) async {
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    var clock = today;
    final notes = NotesStore(store, now: () => clock);
    final tags = TagStore(store);
    prefs = LayoutPrefs(store)..load();
    await notes.load();
    await tags.load();
    String write(String body, int daysAgo, int hour, int minute) {
      clock = DateTime(
        today.year,
        today.month,
        today.day - daysAgo,
        hour,
        minute,
      );
      return notes.create(body: body).id;
    }

    final trip = write('Lisbon trip\nFour days in May', 3, 8, 5);
    final offsite = write('Offsite agenda\nRoom, lunch, the deck', 3, 10, 0);
    final groceries = write('Groceries\nOat milk, lemons', 1, 18, 40);
    final reading = write('Reading list\nThe Overstory', 1, 21, 30);
    final call = write('Call with Arjun\nSend the deck', 0, 9, 12);
    for (final (index, body) in unfiled.indexed) {
      write(body, index * 2, 7 + index, 45);
    }
    clock = today;
    notes.togglePinned(trip);
    notes.togglePinned(reading);
    tags.addTag(groceries, tags.create('Errands')!.id);

    // M02's tree, opened down to Acme, with two drawings for its tile and a
    // note for a later day, which stays off the lists until its day.
    FolderStore? folderStore;
    NoteDayStore? days;
    if (folders) {
      days = NoteDayStore(store);
      await days.load();
      final renewal = write('Renewal notes\nRead the contract first', 0, 8, 30);
      days.setDay(renewal, DateTime(today.year, today.month, today.day + 2));
      folderStore = FolderStore(store);
      await folderStore.load();
      final work = folderStore.create('Work')!;
      final clients = folderStore.create('Clients', parentId: work.id)!;
      final acme = folderStore.create('Acme', parentId: clients.id)!;
      final product = folderStore.create('Product')!;
      final personal = folderStore.create('Personal')!;
      // Covers of their own, the same on every run.
      for (final (folder, colour) in [
        (work, 'slate'),
        (clients, 'sea'),
        (acme, 'peach'),
        (product, 'lilac'),
        (personal, 'sage'),
      ]) {
        folderStore.setLook(folder.id, NotebookLook(colour));
      }
      folderStore.file([trip, reading], personal.id);
      folderStore.file([offsite], work.id);
      folderStore.file([call, if (renewalInAcme) renewal], acme.id);
      prefs.setFolderOpen(work.id, true);
      prefs.setFolderOpen(clients.id, true);
      for (final (title, hour) in [('Shelf plan', 8), ('Deck flow', 9)]) {
        clock = DateTime(today.year, today.month, today.day, hour, 40);
        final drawing = notes.create(drawing: true);
        notes.updateDrawing(drawing.id, NoteDrawing.empty, title: title);
      }
      clock = today;
    }

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tags: tags,
        folders: folderStore,
        days: days,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }
    // Earlier weeks are folded into cards on the rail; open them all.
    final folded = find.byWidgetPredicate(
      (widget) => widget is RecapPeriodCard && !widget.open,
    );
    // At 2× text a card can sit under the bar, so each is brought up first,
    // and Home goes back to its top once they are open.
    if (folded.evaluate().isEmpty) return;
    final position = tester
        .state<ScrollableState>(
          find
              .ancestor(of: folded.first, matching: find.byType(Scrollable))
              .first,
        )
        .position;
    // Opening a month on the rail can bring up its weeks, still folded, so the
    // card tapped is what has to open, not the count of folded cards that has
    // to drop.
    while (folded.evaluate().isNotEmpty) {
      final card = folded.first;
      final key = tester.widget<RecapPeriodCard>(card).key;
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RecapPeriodCard && !widget.open && widget.key == key,
        ),
        findsNothing,
      );
    }
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
  }

  Future<void> shot(WidgetTester tester, String name) async {
    for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
      prefs.appearance = mode;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: name);
      await screenshot('phone-home-$name-${mode.name}');
    }
  }

  final headings = find.byWidgetPredicate(
    (widget) =>
        widget.key == const ValueKey('phone-day-heading') ||
        widget is RecapDayTitle,
  );
  final pinnedCards = find.byKey(const ValueKey('phone-pinned-cards'));
  final viewAll = find.byKey(const ValueKey('sidebar-view-all-pinned'));
  final pinnedPage = find.byKey(const ValueKey('pinned-page'));
  Finder row(String title) => find.widgetWithText(NoteRow, title);

  testWidgets("the list comes a day at a time, under Pinned's cards", (
    tester,
  ) async {
    await launch(tester);

    final days = [
      for (final heading in tester.widgetList(headings))
        if (heading is RecapDayTitle)
          [heading.label, ?heading.date].join(' ')
        else
          tester
              .widgetList<Text>(
                find.descendant(
                  of: find.byWidget(heading),
                  matching: find.byType(Text),
                  matchRoot: true,
                ),
              )
              .map((text) => text.data ?? text.textSpan!.toPlainText())
              .join(' '),
    ];
    expect(days, hasLength(4));
    // Pinned's count is View all's badge, not the heading's (KAP-418).
    expect(days[0], 'Pinned');
    expect(days[1], startsWith('Today '));
    expect(days[2], startsWith('Yesterday '));
    // The older day is in an earlier week, under its card, named by its
    // weekday and date alone.
    expect(days[3], endsWith(' ${older.day}'));
    final tops = [
      for (var i = 0; i < days.length; i++)
        tester.getTopLeft(headings.at(i)).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(tester.getTopLeft(pinnedCards).dy, greaterThan(tops[0]));
    expect(tester.getBottomLeft(pinnedCards).dy, lessThan(tops[1]));

    // Every row under a day's heading says only its time, in the phone's own
    // clock, 12- or 24-hour: the heading already names the day (KAP-997).
    final groceriesTime = clockTime(DateTime(2000, 1, 1, 18, 40));
    for (final (title, day, stamp) in [
      ('Call with Arjun', 0, clockTime(DateTime(2000, 1, 1, 9, 12))),
      ('Groceries', 1, groceriesTime),
      ('Offsite agenda', 2, clockTime(DateTime(2000, 1, 1, 10))),
    ]) {
      final top = tester.getTopLeft(row(title)).dy;
      expect(top, greaterThan(tops[day + 1]), reason: title);
      if (day < 2) expect(top, lessThan(tops[day + 2]), reason: title);
      expect(
        find.descendant(of: row(title), matching: find.text(stamp)),
        findsOneWidget,
        reason: title,
      );
    }
    final dots = find.descendant(
      of: row('Groceries'),
      matching: find.byType(TagDots),
    );
    expect(dots, findsOneWidget);
    // On Home's rows the dots come before the time; only a page's rows, as
    // Pinned's, keep them after it in a slot of their own.
    expect(
      tester.getTopRight(dots).dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(
                of: row('Groceries'),
                matching: find.text(groceriesTime),
              ),
            )
            .dx,
      ),
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sidebar-pinned-heading')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    for (final title in ['Lisbon trip', 'Reading list']) {
      expect(
        find.descendant(of: pinnedCards, matching: find.text(title)),
        findsOneWidget,
        reason: title,
      );
    }
    await shot(tester, 'days');
  });

  testWidgets('View all opens the Pinned page, and Back returns to Notes', (
    tester,
  ) async {
    await launch(tester);

    final ways = [
      'arrow',
      'edge swipe',
      if (AppPlatform.isAndroid) 'system back',
    ];
    for (final way in ways) {
      await tester.tap(viewAll);
      await tester.pumpAndSettle();
      expect(pinnedPage, findsOneWidget);
      expect(pinnedCards, findsNothing);
      expect(row('Lisbon trip'), findsOneWidget);
      expect(row('Reading list'), findsOneWidget);
      expect(row('Groceries'), findsNothing);
      if (way == ways.first) await shot(tester, 'pinned');

      if (way == 'arrow') {
        await tester.tap(find.byKey(const ValueKey('page-back')));
      } else if (way == 'edge swipe') {
        // In from the very edge, as iOS's back swipe starts, beside a card,
        // and past the middle: iOS goes back on a quick swipe or one let go
        // past the middle, and a slow simulator can read 200 pt as slow.
        await tester.timedDragFrom(
          Offset(2, tester.getCenter(row('Lisbon trip')).dy),
          const Offset(300, 0),
          const Duration(milliseconds: 300),
        );
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(pinnedPage, findsNothing, reason: way);
      expect(pinnedCards, findsOneWidget, reason: way);
      expect(row('Groceries'), findsOneWidget, reason: way);
    }
    await shot(tester, 'back');
  });

  testWidgets('at 2× text the cards and days lay out whole', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await launch(tester);
    expect(pinnedCards, findsOneWidget);
    expect(headings, findsWidgets);
    await shot(tester, 'large-text');
  });

  testWidgets("the bar's boards, dark: the Notebooks sidebar (KAP-1004), "
      'Drawings from it (M03) and the + menu open (M05)', (tester) async {
    await launch(tester, folders: true);
    prefs.appearance = AppearanceMode.dark;
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    Future<void> board(String name) async {
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: name);
      await screenshot('phone-bar-$name-dark');
    }

    final title = find.byKey(const ValueKey('phone-list-title'));
    await tap('sidebar-menu');
    expect(find.byKey(const ValueKey('sidebar-panel')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sidebar-place-drawings')),
      findsOneWidget,
    );
    for (final name in ['Work', 'Product', 'Personal']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('Upcoming'), findsNothing);
    await board('notebooks-sidebar');

    await tap('sidebar-place-drawings');
    expect(tester.widget<Text>(title).data, 'Drawings');
    // Drawings takes Notes' place: ☰, and no ← (KAP-1046).
    expect(find.byKey(const ValueKey('page-back')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-menu')), findsOneWidget);
    expect(find.text('Recent'), findsOneWidget);
    await board('m03-drawings');

    await tap('bar-notes');
    await tester.longPress(find.byKey(const ValueKey('phone-new')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone-new-dim')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-new-close')), findsOneWidget);
    expect(find.text('New drawing'), findsOneWidget);
    await board('m05-plus');
    await tap('phone-new-close');
    expect(find.byKey(const ValueKey('phone-new-close')), findsNothing);
  });

  testWidgets("a notebook's Add notes is a sheet of the notes in no "
      'notebook: three ticked, then added, and Undo takes them back out '
      '(KAP-342)', (tester) async {
    await launch(
      tester,
      folders: true,
      unfiled: const [
        'Morning pages\nThree pages, longhand',
        'Kickoff agenda, Northwind\nGoals, people, dates',
        'Invoice, April\n1,200.00 EUR',
        'Pricing follow-up\nSend the new tiers',
      ],
    );
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> board(String name, AppearanceMode mode) async {
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: name);
      await screenshot('phone-$name-${mode.name}');
    }

    // Clients sits in Work, which the sidebar unfolds to reach it. Work's
    // page under the sidebar can show a card named Clients too, so the name
    // is looked for in the sidebar.
    Future<void> openNotebook(String name) async {
      await tap(find.byKey(const ValueKey('sidebar-menu')));
      final panel = find.byKey(const ValueKey('sidebar-panel'));
      Finder inPanel() => find.descendant(of: panel, matching: find.text(name));
      if (inPanel().evaluate().isEmpty) {
        await tap(find.bySemanticsLabel('Unfold Work'));
      }
      await tap(inPanel());
    }

    final sheet = find.byKey(const ValueKey('add-notes'));
    Finder inSheet(String text) =>
        find.descendant(of: sheet, matching: find.text(text));
    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      prefs.appearance = mode;
      await openNotebook('Clients');
      // Add notes is in the page's ···: the page's one search is the ask
      // bar at its foot.
      await tap(find.byKey(const ValueKey('page-list-more')));
      await tap(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'notebook-add-',
              ),
        ),
      );
      expect(inSheet('Add notes to Clients'), findsOneWidget);
      expect(inSheet('Groceries'), findsOneWidget);
      expect(inSheet('Call with Arjun'), findsNothing);
      for (final title in [
        'Kickoff agenda, Northwind',
        'Invoice, April',
        'Pricing follow-up',
      ]) {
        await tap(inSheet(title));
      }
      expect(inSheet('Add 3 notes'), findsOneWidget);
      await board('folder-add-notes', mode);

      // On a device a toast's lifetime is an animation, so pumpAndSettle
      // would run it out: it is waited for as it arrives, with the sheet
      // gone, and Undo is pressed right after the shot.
      final added = find.text('Added 3 notes to “Clients”');
      await tester.tap(find.byKey(const ValueKey('add-notes-add')));
      await pumpUntil(
        tester,
        () => shown(tester, added) && sheet.evaluate().isEmpty,
      );
      expect(sheet, findsNothing);
      expect(added, findsOneWidget);
      expect(row('Invoice, April'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await screenshot('phone-folder-notes-added-${mode.name}');

      await tester.tap(find.text('Undo'));
      await pumpUntil(tester, () => row('Invoice, April').evaluate().isEmpty);
      expect(row('Invoice, April'), findsNothing);
      await tap(find.byKey(const ValueKey('bar-notes')));
    }
  });

  testWidgets("a notebook's page counts what it lists: Renewal notes, in "
      "Acme for the day after tomorrow, is out of Clients' title until its "
      'day, and the sidebar still counts it (KAP-352)', (tester) async {
    await launch(tester, folders: true, renewalInAcme: true);
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.byKey(const ValueKey('sidebar-menu')));
    if (find.text('Clients').evaluate().isEmpty) {
      await tap(find.bySemanticsLabel('Unfold Work'));
    }
    await shot(tester, 'kap352-sidebar');
    await tap(find.text('Clients'));
    expect(row('Call with Arjun'), findsOneWidget);
    expect(row('Renewal notes'), findsNothing);
    expect(tester.widget<PhoneListTitle>(find.byType(PhoneListTitle)).count, 1);
    await shot(tester, 'kap352-clients');
  });

  testWidgets('Archive opens from the filter, and Back comes Home with the '
      'app still open (KAP-305)', (tester) async {
    await launch(tester);
    final homeTitle = find.byKey(const ValueKey('home-title-notes'));
    final ways = ['edge swipe', if (AppPlatform.isAndroid) 'system back'];
    for (final way in ways) {
      if (find.byKey(const ValueKey('phone-filter-row')).evaluate().isEmpty) {
        await openPageFilters(tester);
      }
      await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-archive')));
      await tester.pumpAndSettle();
      expect(homeTitle, findsNothing, reason: way);

      if (way == 'edge swipe') {
        // Past the middle, as the Pinned page's: see above.
        await tester.timedDragFrom(
          const Offset(2, 420),
          const Offset(300, 0),
          const Duration(milliseconds: 300),
        );
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      expect(homeTitle, findsOneWidget, reason: way);
    }
  });
}
