import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart' show KapyPageBar;
import 'package:kapy_notes/ui/notes_list.dart' show NoteListRowFace;
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';

final _now = DateTime(2025, 11, 19, 9, 41);

late MemoryStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late FolderStore folders;
late TaskLibrary tasks;
late Folder work;
late Folder trips;

Map<String, Object?> _note(String id, String body) => {
  'id': id,
  'body': body,
  'createdAt': _now.millisecondsSinceEpoch,
  'updatedAt': _now.millisecondsSinceEpoch,
};

Finder _treeRow(Folder folder) =>
    find.byKey(ValueKey('notebook-row-${folder.id}'));
Finder _item(String action, Folder folder) =>
    find.byKey(ValueKey('notebook-$action-${folder.id}'));
NoteListRowFace _faceOf(WidgetTester tester, String id) => tester
    .widgetList<NoteListRowFace>(find.byType(NoteListRowFace))
    .lastWhere((face) => face.note.id == id);
Finder _noteRow(String id) => find.byWidgetPredicate(
  (widget) => widget is NoteRow && widget.note.id == id,
);

/// A full-screen iPad on its side, its notebooks' tree open.
Future<void> _pump(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1180, 820);
  addTearDown(tester.view.reset);
  await notes.load();
  prefs.load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: ShortcutPrefs(store)..load(),
      tags: TagStore(store, now: () => _now),
      folders: folders,
      tasks: tasks,
    ),
  );
  await tester.runAsync(tasks.reconcileNow);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('rail-notebooks')));
  await tester.pumpAndSettle();
}

Future<void> _openPage(WidgetTester tester, Folder folder) async {
  await tester.tap(_treeRow(folder));
  await tester.pumpAndSettle();
  expect(
    tester.widget<Text>(find.byKey(const ValueKey('notebook-page-title'))).data,
    folder.name,
  );
}

/// A finger on [from], held [hold] before it moves to [to] and lets go;
/// with no [to], let go where it was held.
Future<void> _finger(
  WidgetTester tester,
  Finder from, {
  Finder? to,
  Duration hold = kLongPressTimeout,
}) async {
  final gesture = await tester.startGesture(
    tester.getCenter(from.last),
    kind: PointerDeviceKind.touch,
  );
  await tester.pump(hold + const Duration(milliseconds: 50));
  if (to != null) {
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(to));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      _note('groceries', 'Groceries\nOat milk'),
      _note('lisbon', 'Lisbon\nFlights'),
      _note('packing', 'Packing list\nPassports'),
    ];
    notes = NotesStore(store, now: () => _now);
    prefs = LayoutPrefs(store);
    folders = FolderStore(store, now: () => _now);
    await folders.load();
    work = folders.create('Work')!;
    trips = folders.create('Trips')!;
    folders.file(['lisbon', 'packing'], trips.id);
    tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => _now,
    );
  });

  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  testWidgets("a tablet's rail has Notebooks: its tree's rows are at least 44 "
      "tall, and a tap opens a notebook's page beside it", (tester) async {
    await _pump(tester);
    for (final folder in [work, trips]) {
      expect(_treeRow(folder), findsOneWidget);
      expect(tester.getSize(_treeRow(folder)).height, greaterThanOrEqualTo(44));
    }
    await _openPage(tester, trips);
    expect(_noteRow('lisbon'), findsWidgets);
    expect(_noteRow('packing'), findsWidgets);
    // Its own notebook's path would read the same on every row.
    expect(_faceOf(tester, 'lisbon').place, isNull);

    await tester.tap(find.byKey(const ValueKey('rail-notes')));
    await tester.pumpAndSettle();
    expect(_faceOf(tester, 'lisbon').place, 'Trips');
  });

  testWidgets('a finger files a note by holding it and carrying it onto a '
      'notebook in the tree; a quick swipe files nothing', (tester) async {
    await _pump(tester);
    await _openPage(tester, trips);

    await _finger(
      tester,
      _noteRow('lisbon'),
      to: _treeRow(work),
      hold: const Duration(milliseconds: 100),
    );
    expect(folders.tree.folderOf('lisbon'), trips.id);

    await _finger(tester, _noteRow('lisbon'), to: _treeRow(work));
    expect(folders.tree.folderOf('lisbon'), work.id);
    expect(find.text('Moved to “Work”'), findsOneWidget);
    // Its toast keeps above the search bar, a menu open over them or not.
    final toast = find.text('Moved to “Work”');
    final bar = find.byType(KapyPageBar);
    expect(tester.getRect(toast).bottom, lessThan(tester.getRect(bar).top));
    await _finger(tester, _treeRow(trips));
    expect(_item('open', trips), findsOneWidget);
    expect(tester.getRect(toast).bottom, lessThan(tester.getRect(bar).top));
  });

  testWidgets('a note held and let go where it was opens its menu and files '
      'nothing', (tester) async {
    await _pump(tester);
    await _openPage(tester, trips);
    await _finger(tester, _noteRow('packing'));
    expect(
      find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> && key.value.endsWith('-note-packing');
      }),
      findsWidgets,
    );
    expect(folders.tree.folderOf('packing'), trips.id);
    expect(find.text('Open to the side'), findsOneWidget);
    expect(find.text('Ctrl+Enter'), findsNothing);
    expect(find.text('Alt+Click'), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('notebook-page-title')))
          .data,
      trips.name,
    );
  });

  testWidgets("a notebook held in the tree and let go opens its menu, which "
      'names no keys', (tester) async {
    await _pump(tester);
    await _finger(tester, _treeRow(work));
    for (final action in ['open', 'tab', 'inside', 'rename', 'pin', 'add']) {
      expect(_item(action, work), findsOneWidget, reason: action);
    }
    expect(find.text('F2'), findsNothing);
    expect(find.text('Ctrl+Enter'), findsNothing);
    expect(find.text('⌘↵'), findsNothing);
    await tester.tap(_item('pin', work));
    await tester.pumpAndSettle();
    expect(folders.tree.byId(work.id)!.pinned, isTrue);
  });

  testWidgets("a hold on a notebook's card, or its pin, opens its menu", (
    tester,
  ) async {
    final spain = folders.create('Spain', parentId: trips.id)!;
    folders.setPinned(work.id, pinned: true);
    await _pump(tester);
    await _openPage(tester, trips);
    await tester.longPress(find.byKey(ValueKey('notebook-card-${spain.id}')));
    await tester.pumpAndSettle();
    expect(_item('open', spain), findsOneWidget);
    await tester.tapAt(const Offset(1100, 700));
    await tester.pumpAndSettle();
    expect(_item('open', spain), findsNothing);

    await tester.tap(find.byKey(const ValueKey('rail-notes')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(ValueKey('notebook-pin-${work.id}')));
    await tester.pumpAndSettle();
    expect(_item('open', work), findsOneWidget);
  });

  testWidgets('a finger carries a notebook into another by holding it; moved '
      'before the hold, it moves nothing', (tester) async {
    await _pump(tester);
    await _finger(
      tester,
      _treeRow(trips),
      to: _treeRow(work),
      hold: const Duration(milliseconds: 100),
    );
    expect(folders.tree.byId(trips.id)!.parentId, isNull);
    expect(find.byType(PopupMenuItem<String>), findsNothing);

    await _finger(tester, _treeRow(trips), to: _treeRow(work));
    expect(folders.tree.byId(trips.id)!.parentId, work.id);
  });

  testWidgets('a finger that moves before the hold scrolls: resting after, '
      'it still carries nothing', (tester) async {
    await _pump(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(_treeRow(trips)),
      kind: PointerDeviceKind.touch,
    );
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveTo(tester.getCenter(_treeRow(work)));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(folders.tree.byId(trips.id)!.parentId, isNull);
    expect(find.byType(PopupMenuItem<String>), findsNothing);
  });

  testWidgets('a notebook held and carried down the tree moves it, not the '
      'list', (tester) async {
    final shelves = [
      for (var i = 0; i < 30; i++)
        folders.create('Shelf ${i.toString().padLeft(2, '0')}')!,
    ];
    await _pump(tester);
    final list = find.byKey(const ValueKey('notebooks-tree'));
    double offset() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position
        .pixels;
    expect(offset(), 0);
    final gesture = await tester.startGesture(
      tester.getCenter(_treeRow(shelves[2])),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (var step = 0; step < 6; step++) {
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offset(), 0, reason: 'the list stays where it was');
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
