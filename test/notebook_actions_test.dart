import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart' show AppFonts;
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/note_lift.dart';
import 'package:kapy_notes/ui/notebook_actions.dart';
import 'package:kapy_notes/ui/notebooks_sidebar.dart' show SidebarMenuButton;
import 'package:kapy_notes/ui/notes_list.dart' show NotesShow;
import 'package:kapy_notes/ui/sidebar.dart' show PhonePinnedCards;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore, showInFilter;
import 'support/haptics.dart';
import 'test_fonts.dart';

final _now = DateTime(2025, 11, 19, 9, 41);

late MemoryStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late FolderStore folders;
late TaskLibrary tasks;

Map<String, Object?> _note(String id, String body) => {
  'id': id,
  'body': body,
  'createdAt': _now.millisecondsSinceEpoch,
  'updatedAt': _now.millisecondsSinceEpoch,
};

final _menu = find.byKey(const ValueKey('sidebar-menu'));
final _panel = find.byKey(const ValueKey('sidebar-panel'));
final _more = find.byKey(const ValueKey('page-list-more'));
final _sidebarField = find.byKey(const ValueKey('sidebar-name-field'));
final _pageField = find.byKey(const ValueKey('page-name-field'));

Finder _row(Folder folder) =>
    find.byKey(ValueKey('sidebar-notebook-${folder.id}'));
Finder _cover(Folder folder) =>
    find.byKey(ValueKey('sidebar-cover-${folder.id}'));
Finder _page(Folder folder) =>
    find.byKey(ValueKey('phone-folder-${folder.id}'));
Finder _item(String action, Folder folder) =>
    find.byKey(ValueKey('notebook-$action-${folder.id}'));
Finder _moveRow(Folder folder) =>
    find.byKey(ValueKey('notebook-move-${folder.id}'));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pump(WidgetTester tester, {bool grid = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(393, 852);
  addTearDown(tester.view.reset);
  await notes.load();
  prefs.load();
  if (grid) prefs.notebooksGrid = true;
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
  final back = find.byKey(const ValueKey('note-back'));
  if (back.evaluate().isNotEmpty) await _tap(tester, back);
}

Future<void> _open(WidgetTester tester) async {
  await _tap(tester, _menu.first);
  expect(_panel, findsOneWidget);
}

Future<void> _openPage(
  WidgetTester tester,
  Folder folder, {
  bool grid = false,
}) async {
  await _open(tester);
  await _tap(
    tester,
    grid
        ? _cover(folder)
        : find.descendant(of: _row(folder), matching: find.text(folder.name)),
  );
  expect(_page(folder), findsOneWidget);
}

Future<void> _unfold(WidgetTester tester, Folder folder) =>
    _tap(tester, find.byKey(ValueKey('sidebar-fold-${folder.id}')));

/// A hold on [finder], let go where it was.
Future<void> _hold(WidgetTester tester, Finder finder) async {
  await tester.longPress(finder);
  await tester.pumpAndSettle();
}

/// A hold on [from] that then moves past the lift, the menu up meanwhile.
Future<TestGesture> _lift(
  WidgetTester tester,
  Finder from, {
  Offset by = const Offset(0, 14),
}) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 300));
  await gesture.moveBy(by);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return gesture;
}

/// A hold on [from] that carries it to [to] and lets go there.
Future<void> _carry(
  WidgetTester tester,
  Finder from,
  Offset Function() to,
) async {
  final gesture = await _lift(tester, from);
  await gesture.moveTo(to());
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

/// When the stored notebook called [name] got that name, for sync.
num? _nameStamp(String name) {
  num? find(Object? node) {
    if (node is Map) {
      if (node['name'] case {'v': final v, 'at': final num at} when v == name) {
        return at;
      }
      for (final value in node.values) {
        if (find(value) case final at?) return at;
      }
    } else if (node is List) {
      for (final value in node) {
        if (find(value) case final at?) return at;
      }
    }
    return null;
  }

  return find(store.data['folders.v1']);
}

/// The actions on [folder]'s menu, in order.
List<String> _items(Folder folder) => [
  for (final element in find.byWidgetPredicate((widget) {
    final key = widget.key;
    return key is ValueKey<String> &&
        RegExp(r'^notebook-[a-z]+-').hasMatch(key.value) &&
        key.value.endsWith('-${folder.id}') &&
        key.value.split('-').length == 2 + folder.id.split('-').length;
  }).evaluate())
    (element.widget.key! as ValueKey<String>).value.split('-')[1],
];

void main() {
  setUpAll(loadTestFonts);

  late Folder work;
  late Folder clients;
  late Folder trips;

  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      _note('groceries', 'Groceries\nOat milk'),
      _note('brief', 'Acme brief\nScope and dates'),
      _note('invoice', 'Acme invoice\nNet 30'),
      _note('lisbon', 'Lisbon\nFlights'),
      _note('loose', 'Loose ends\nCall the bank'),
    ];
    notes = NotesStore(store, now: () => _now);
    prefs = LayoutPrefs(store);
    folders = FolderStore(store, now: () => _now);
    await folders.load();
    work = folders.create('Work')!;
    clients = folders.create('Clients', parentId: work.id)!;
    trips = folders.create('Trips')!;
    folders.file(['brief'], work.id);
    folders.file(['invoice'], clients.id);
    folders.file(['lisbon'], trips.id);
    tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => _now,
    );
  });

  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  group('the menu', () {
    testWidgets('a hold in the sidebar offers Open first, then the rest, with '
        'Delete… last', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      expect(_items(trips), [
        'open',
        'inside',
        'rename',
        'cover',
        'move',
        'pin',
        'add',
        'delete',
      ]);
      expect(find.text('Pin'), findsOneWidget);
      for (final item in ['open', 'rename', 'delete']) {
        expect(tester.getSize(_item(item, trips)).height, 44);
      }
      await _tap(tester, _item('open', trips));
      expect(_page(trips), findsOneWidget);
      expect(_panel, findsNothing);
    });

    testWidgets('a hold that opens the menu is felt once', (tester) async {
      await _pump(tester);
      await _open(tester);
      final felt = listenForHaptics();
      await _hold(tester, _row(trips));
      expect(_item('open', trips), findsOneWidget);
      expect(felt, [Felt.medium]);
    });

    testWidgets("··· on a notebook's page offers the same without Open, and "
        'Unpin once it is pinned', (tester) async {
      folders.setPinned(trips.id, pinned: true);
      await _pump(tester);
      await _openPage(tester, trips);
      expect(tester.getSize(_more).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(_more).height, greaterThanOrEqualTo(44));
      await _tap(tester, _more);
      expect(_items(trips), [
        'inside',
        'rename',
        'cover',
        'move',
        'pin',
        'add',
        'delete',
      ]);
      expect(find.text('Unpin'), findsOneWidget);
    });

    testWidgets('a hold on a cover in the grid offers it too', (tester) async {
      await _pump(tester, grid: true);
      await _open(tester);
      await _hold(tester, _cover(work));
      expect(_item('open', work), findsOneWidget);
    });

    testWidgets("Home's Notes has no ···", (tester) async {
      await _pump(tester);
      expect(_more, findsNothing);
    });
  });

  group('Rename', () {
    testWidgets('from a hold in the list it is renamed in place, and Return '
        'saves it, stamped for sync', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('rename', trips));
      expect(_panel, findsOneWidget);
      expect(
        find.descendant(of: _row(trips), matching: _sidebarField),
        findsOneWidget,
      );
      final stamped = _nameStamp('Trips')!;
      await tester.enterText(_sidebarField, 'Holidays');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.name, 'Holidays');
      expect(_nameStamp('Holidays'), greaterThan(stamped));
      expect(
        find.descendant(of: _row(trips), matching: find.text('Holidays')),
        findsOneWidget,
      );
    });

    testWidgets('a tap elsewhere saves it, and a cleared name keeps the old '
        'one', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('rename', trips));
      await tester.enterText(_sidebarField, 'Away');
      await tester.tapAt(
        tester.getRect(_panel).bottomCenter - const Offset(0, 120),
      );
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.name, 'Away');

      await _hold(tester, _row(trips));
      await _tap(tester, _item('rename', trips));
      await tester.enterText(_sidebarField, '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.name, 'Away');
    });

    testWidgets('a name already used beside it says so and keeps the old one', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('rename', trips));
      await tester.enterText(_sidebarField, 'work');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('There’s already a work here'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.name, 'Trips');
      // With the sidebar open, the toast sits on it, just above its foot.
      final toast = tester.getRect(find.byKey(const ValueKey('toast-surface')));
      final panel = tester.getRect(_panel);
      final foot = tester.getRect(
        find.byKey(const ValueKey('sidebar-new-notebook')),
      );
      expect(toast.left, greaterThanOrEqualTo(panel.left));
      expect(toast.right, lessThanOrEqualTo(panel.right));
      expect(toast.bottom, lessThanOrEqualTo(foot.top));
      expect(toast.bottom, greaterThan(foot.top - 40));
    });

    testWidgets("from the page's ··· it is renamed in the page's title", (
      tester,
    ) async {
      await _pump(tester);
      await _openPage(tester, trips);
      await _tap(tester, _more);
      await _tap(tester, _item('rename', trips));
      expect(_panel, findsNothing);
      expect(_pageField, findsOneWidget);
      await tester.enterText(_pageField, 'Holidays');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.name, 'Holidays');
      expect(_pageField, findsNothing);
      expect(find.text('Holidays'), findsWidgets);
    });

    testWidgets('a notebook inside another, held on its card in the grid '
        "layout, is renamed on its own page", (tester) async {
      await _pump(tester, grid: true);
      await _openPage(tester, work, grid: true);
      await _hold(tester, find.byKey(ValueKey('page-notebook-${clients.id}')));
      await _tap(tester, _item('rename', clients));
      expect(_page(clients), findsOneWidget);
      await tester.enterText(_pageField, 'Customers');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(clients.id)!.name, 'Customers');
    });
  });

  group('New notebook inside', () {
    testWidgets('from a hold in the list it is named in place under it, '
        'unfolded, and Return saves it inside', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('inside', trips));
      final naming = find.byKey(const ValueKey('sidebar-naming'));
      expect(naming, findsOneWidget);
      expect(
        tester.getRect(naming).top,
        greaterThanOrEqualTo(tester.getRect(_row(trips)).bottom - 1),
      );
      await tester.enterText(_sidebarField, 'Lisbon');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final lisbon = folders.tree.childrenOf(trips.id).single;
      expect(lisbon.name, 'Lisbon');
      expect(lisbon.look, isNotNull);
      expect(prefs.openFolders, contains(trips.id));
      expect(_row(lisbon), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Lisbon').last).dx,
        greaterThan(tester.getTopLeft(find.text('Trips').last).dx),
      );
    });

    testWidgets('an empty name makes nothing', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('inside', trips));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.childrenOf(trips.id), isEmpty);
    });

    testWidgets("from the page's ··· it is named among the page's own "
        'notebooks', (tester) async {
      await _pump(tester);
      await _openPage(tester, work);
      await _tap(tester, _more);
      await _tap(tester, _item('inside', work));
      expect(find.byKey(const ValueKey('page-naming')), findsOneWidget);
      await tester.enterText(_pageField, 'Acme');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final acme = folders.tree
          .childrenOf(work.id)
          .singleWhere((f) => f.name == 'Acme');
      expect(acme.look, isNotNull);
      expect(find.byKey(ValueKey('page-notebook-${acme.id}')), findsOneWidget);
      expect(find.byKey(const ValueKey('page-naming')), findsNothing);
    });

    testWidgets('one already there says so and makes nothing', (tester) async {
      await _pump(tester);
      await _openPage(tester, work);
      await _tap(tester, _more);
      await _tap(tester, _item('inside', work));
      await tester.enterText(_pageField, 'clients');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('There’s already a clients here'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.childrenOf(work.id), hasLength(1));
    });
  });

  group("New notebook in the phone's +", () {
    final plus = find.byKey(const ValueKey('phone-new'));
    final newNotebook = find.byKey(const ValueKey('phone-new-notebook'));

    /// What New offers, in order.
    List<String> offered(WidgetTester tester) => [
      for (final element
          in find
              .byWidgetPredicate(
                (widget) =>
                    widget.key is ValueKey<String> &&
                    (widget.key! as ValueKey<String>).value.startsWith(
                      'phone-new-',
                    ) &&
                    widget is InkWell,
              )
              .evaluate())
        (element.widget.key! as ValueKey<String>).value.substring(10),
    ];

    testWidgets('on Notes it comes last, and makes one at the top, named at '
        "the sidebar's foot as its own New notebook does", (tester) async {
      await _pump(tester);
      await _tap(tester, plus);
      expect(offered(tester).last, 'notebook');
      expect(find.text('New notebook'), findsOneWidget);
      await _tap(tester, newNotebook);
      expect(_panel, findsOneWidget);
      final naming = find.byKey(const ValueKey('sidebar-naming'));
      expect(naming, findsOneWidget);
      expect(
        tester.getRect(naming).top,
        greaterThan(tester.getRect(_row(trips)).bottom - 1),
      );
      await tester.enterText(_sidebarField, 'Reading');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final reading = folders.tree.top.singleWhere((f) => f.name == 'Reading');
      expect(reading.parentId, isNull);
      expect(reading.look, isNotNull);
      expect(_row(reading), findsOneWidget);
    });

    testWidgets('on Notes with the grid, it is named on a new cover', (
      tester,
    ) async {
      await _pump(tester, grid: true);
      await _tap(tester, plus);
      await _tap(tester, newNotebook);
      expect(_panel, findsOneWidget);
      await tester.enterText(_sidebarField, 'Reading');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.top.map((f) => f.name), contains('Reading'));
    });

    testWidgets('in a notebook it makes one inside it, named in place at the '
        "top of its page, as ··· › New notebook inside does", (tester) async {
      await _pump(tester);
      await _openPage(tester, work);
      await _tap(tester, plus);
      expect(offered(tester).last, 'notebook');
      await _tap(tester, newNotebook);
      expect(_panel, findsNothing);
      final naming = find.byKey(const ValueKey('page-naming'));
      expect(naming, findsOneWidget);
      expect(
        tester.getRect(naming).bottom,
        lessThan(tester.getRect(find.text('Acme brief').first).top),
      );
      await tester.enterText(_pageField, 'Acme');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final acme = folders.tree
          .childrenOf(work.id)
          .singleWhere((f) => f.name == 'Acme');
      expect(acme.look, isNotNull);
      expect(find.byKey(ValueKey('page-notebook-${acme.id}')), findsOneWidget);
      expect(_page(work), findsOneWidget);
    });

    testWidgets('in a notebook inside another it makes one inside that one', (
      tester,
    ) async {
      await _pump(tester);
      await _openPage(tester, work);
      await _tap(tester, find.byKey(ValueKey('page-notebook-${clients.id}')));
      expect(_page(clients), findsOneWidget);
      await _tap(tester, plus);
      await _tap(tester, newNotebook);
      await tester.enterText(_pageField, 'Acme');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.childrenOf(clients.id).single.name, 'Acme');
      expect(folders.tree.childrenOf(work.id).single.id, clients.id);
    });

    testWidgets('an empty name makes nothing, and one already there says so '
        'and makes nothing', (tester) async {
      await _pump(tester);
      await _openPage(tester, work);
      await _tap(tester, plus);
      await _tap(tester, newNotebook);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.childrenOf(work.id), hasLength(1));
      expect(find.byKey(const ValueKey('page-naming')), findsNothing);

      await _tap(tester, plus);
      await _tap(tester, newNotebook);
      await tester.enterText(_pageField, 'clients');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('There’s already a clients here'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.childrenOf(work.id), hasLength(1));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_page(work), findsNothing);
      await _tap(tester, plus);
      await _tap(tester, newNotebook);
      await tester.enterText(_sidebarField, 'trips');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('There’s already a trips here'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.top, hasLength(2));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);

      await _tap(tester, plus);
      await _tap(tester, newNotebook);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.top, hasLength(2));
    });

    testWidgets('a notebook as deep as they go offers none, the one above '
        'it still does, and ··· keeps what it has', (tester) async {
      final chain = [work, clients];
      while (chain.last.depth < folderDepthMax) {
        chain.add(
          folders.create(
            'Level ${chain.last.depth + 1}',
            parentId: chain.last.id,
          )!,
        );
      }
      await _pump(tester);
      await _openPage(tester, work);
      for (final folder in chain.skip(1)) {
        await _tap(tester, find.byKey(ValueKey('page-notebook-${folder.id}')));
        expect(_page(folder), findsOneWidget);
        await _tap(tester, plus);
        expect(
          offered(tester).contains('notebook'),
          folder.depth < folderDepthMax,
          reason: folder.name,
        );
        await _tap(tester, find.byKey(const ValueKey('phone-new-close')));
      }
      await _tap(tester, _more);
      expect(_items(chain.last), contains('inside'));
    });

    testWidgets('Pinned offers it; Tasks, Calendar, Drawings and Archive '
        'have none', (tester) async {
      Future<List<String>> holdPlus() async {
        await tester.longPress(plus);
        await tester.pumpAndSettle();
        final shown = offered(tester);
        await _tap(tester, find.byKey(const ValueKey('phone-new-close')));
        return shown;
      }

      (store.data['notes.v1']! as List<Map<String, Object?>>).addAll([
        _note('pasta', 'Pasta\nTomatoes'),
        _note('gym', 'Gym\nLegs'),
      ]);
      await _pump(tester);
      for (final id in [
        'groceries',
        'loose',
        'lisbon',
        'pasta',
        'gym',
        'brief',
      ]) {
        notes.togglePinned(id);
      }
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('sidebar-view-all-pinned')));
      expect(find.byKey(const ValueKey('pinned-page')), findsOneWidget);
      expect(await holdPlus(), contains('notebook'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      for (final tab in ['bar-tasks', 'bar-calendar']) {
        await _tap(tester, find.byKey(ValueKey(tab)));
        expect(await holdPlus(), isNot(contains('notebook')), reason: tab);
      }
      await _tap(tester, find.byKey(const ValueKey('bar-notes')));
      expect(await holdPlus(), contains('notebook'));

      await _open(tester);
      await _tap(tester, find.byKey(const ValueKey('sidebar-place-drawings')));
      expect(await holdPlus(), isNot(contains('notebook')), reason: 'Drawings');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await showInFilter(tester, NotesShow.archive);
      expect(await holdPlus(), isNot(contains('notebook')), reason: 'Archive');
    });

    testWidgets('at 2× text its words are whole', (tester) async {
      await _pump(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await _tap(tester, plus);
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(of: newNotebook, matching: find.byType(RichText)),
      );
      expect(words.didExceedMaxLines, isFalse);
      expect(tester.getRect(newNotebook).top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    });
  });

  group('one search on every page: the ask bar at its foot', () {
    final bar = find.byKey(const ValueKey('kapy-ask-bar'));
    final well = find.byKey(const ValueKey('sidebar-search-box'));
    final box = find.byKey(const ValueKey('kapy-ask-box'));
    final askField = find.byKey(const ValueKey('kapy-ask-field'));
    final chip = find.byKey(const ValueKey('notes-filter-chip'));
    final row = find.byKey(const ValueKey('phone-filter-row'));

    void expectOneSearch(String page) {
      expect(well, findsNothing, reason: page);
      expect(bar, findsOneWidget, reason: page);
    }

    testWidgets('a notebook with notes, with notebooks inside, an empty one, '
        'Drawings, Pinned and Archive have no well', (tester) async {
      (store.data['notes.v1']! as List<Map<String, Object?>>).add({
        ..._note('old', 'Old plans\nFrom last year'),
        'archivedAt': _now.millisecondsSinceEpoch,
      });
      final empty = folders.create('Empty')!;
      await _pump(tester);
      expectOneSearch('Notes');
      await _openPage(tester, work);
      expectOneSearch('a notebook with notebooks inside');
      await _tap(tester, find.byKey(ValueKey('page-notebook-${clients.id}')));
      expectOneSearch('a notebook with notes');
      await _tap(tester, find.byKey(const ValueKey('page-back')));
      await _openPage(tester, empty);
      expect(find.text('Nothing in this notebook yet'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('phone-folder-empty-add')),
        findsOneWidget,
      );
      expectOneSearch('an empty notebook');
      await _open(tester);
      await _tap(tester, find.byKey(const ValueKey('sidebar-place-drawings')));
      expectOneSearch('Drawings');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      notes.togglePinned('groceries');
      await tester.pumpAndSettle();
      await showInFilter(tester, NotesShow.archive);
      expect(find.text('Old plans'), findsWidgets);
      expectOneSearch('Archive');
      expect(chip, findsNothing, reason: 'Archive is the page, not a filter');
    });

    testWidgets("in a notebook the box's View opens the filters; a filter "
        'shows the Filtered chip under the title, which opens them again, '
        'and its × clears it there', (tester) async {
      await _pump(tester);
      await _openPage(tester, work);
      expect(row, findsNothing);
      await _tap(tester, bar);
      await _tap(tester, find.byKey(const ValueKey('kapy-ask-view')));
      expect(box, findsNothing);
      expect(row, findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('sidebar-notes-filter')));
      await _tap(tester, find.byKey(const ValueKey('media-filter-Voice')));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, bar);
      await _tap(tester, find.byKey(const ValueKey('kapy-ask-view')));
      expect(row, findsNothing);
      expect(chip, findsOneWidget);
      final title = tester.getRect(
        find.descendant(of: _page(work), matching: find.text('Work')).first,
      );
      expect(tester.getRect(chip).top, greaterThan(title.bottom));
      expect(tester.getTopLeft(chip).dx, 20);
      expect(find.text('Acme brief'), findsNothing);

      await _tap(tester, find.byKey(const ValueKey('notes-filter-chip-open')));
      expect(row, findsOneWidget);
      await _tap(tester, bar);
      await _tap(tester, find.byKey(const ValueKey('kapy-ask-view')));
      await _tap(tester, find.byKey(const ValueKey('notes-filter-chip-clear')));
      expect(chip, findsNothing);
      expect(_page(work), findsOneWidget);
      expect(find.text('Acme brief'), findsWidgets);
    });

    testWidgets("in Archive the Filtered chip names only the filter, never "
        "Archive, and its × keeps Archive", (tester) async {
      (store.data['notes.v1']! as List<Map<String, Object?>>).add({
        ..._note('old', 'Old plans\nFrom last year'),
        'archivedAt': _now.millisecondsSinceEpoch,
      });
      await _pump(tester);
      await showInFilter(tester, NotesShow.archive);
      expect(find.text('Old plans'), findsWidgets);
      expect(chip, findsNothing, reason: 'Archive is the page, not a filter');
      await _tap(tester, find.byKey(const ValueKey('sidebar-notes-filter')));
      await _tap(tester, find.byKey(const ValueKey('media-filter-Voice')));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, bar);
      await _tap(tester, find.byKey(const ValueKey('kapy-ask-view')));
      expect(row, findsNothing);
      expect(chip, findsOneWidget);
      expect(
        find.descendant(of: chip, matching: find.textContaining('Archive')),
        findsNothing,
      );
      expect(
        find.descendant(of: chip, matching: find.textContaining('Filtered: ')),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const ValueKey('notes-filter-chip-clear')));
      expect(chip, findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('phone-list-title')))
            .data,
        'Archive',
      );
      expect(find.text('Old plans'), findsWidgets);
    });

    testWidgets('from a notebook the box finds its notes, the notebooks and '
        'what Archive holds, which opens narrowed with Clear search', (
      tester,
    ) async {
      (store.data['notes.v1']! as List<Map<String, Object?>>).add({
        ..._note('old', 'Acme old brief\nFrom last year'),
        'archivedAt': _now.millisecondsSinceEpoch,
      });
      await _pump(tester);
      await _openPage(tester, work);
      await _tap(tester, bar);
      await tester.enterText(askField, 'acme');
      await tester.pumpAndSettle();
      Finder inBox(String key) =>
          find.descendant(of: box, matching: find.byKey(ValueKey(key)));
      expect(inBox('command-menu-row-Acme brief'), findsOneWidget);
      expect(inBox('command-menu-row-Acme invoice'), findsOneWidget);
      await tester.enterText(askField, 'clients');
      await tester.pumpAndSettle();
      expect(inBox('command-menu-row-Clients'), findsOneWidget);
      await tester.enterText(askField, 'old brief');
      await tester.pumpAndSettle();
      await _tap(tester, inBox('command-menu-row-1 more in Archive'));
      expect(box, findsNothing);
      final query = find.byKey(const ValueKey('sidebar-query'));
      expect(query, findsOneWidget);
      expect(tester.getTopLeft(query).dx, 20);
      // A chip as wide as its words, as the Filtered chip is, never a
      // second search field over the bar (KAP-1046).
      expect(tester.getSize(query).height, 32);
      expect(tester.getSize(query).width, lessThan(160));
      expect(
        find.descendant(of: query, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Search, old brief',
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Clear search'), findsOneWidget);
      expect(find.text('Acme old brief'), findsWidgets);
      await _tap(tester, find.byKey(const ValueKey('sidebar-query-clear')));
      expect(query, findsNothing);
    });
  });

  group("a page picked in the sidebar takes Notes' place (KAP-1046)", () {
    final back = find.byKey(const ValueKey('page-back'));
    final home = find.byKey(const ValueKey('home-title-notes'));
    final title = find.byKey(const ValueKey('phone-list-title'));
    final account = find.byKey(const ValueKey('phone-account'));
    final drawings = find.byKey(const ValueKey('sidebar-place-drawings'));
    final bar = find.byKey(const ValueKey('kapy-ask-bar'));
    final box = find.byKey(const ValueKey('kapy-ask-box'));
    final askField = find.byKey(const ValueKey('kapy-ask-field'));
    Finder card(Folder folder) =>
        find.byKey(ValueKey('page-notebook-${folder.id}'));
    String titled(WidgetTester tester) => tester.widget<Text>(title).data!;

    void expectMenu(String page) {
      expect(_menu, findsOneWidget, reason: page);
      expect(back, findsNothing, reason: page);
    }

    void expectBack(String page) {
      expect(back, findsOneWidget, reason: page);
      expect(_menu, findsNothing, reason: page);
    }

    /// Taps [place] in the open sidebar and checks the page is where it
    /// ends from the first frame: it changes in place, with no slide.
    Future<void> pickInPlace(WidgetTester tester, Finder place) async {
      await tester.tap(place);
      await tester.pump();
      final first = tester.getTopLeft(title);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title), first, reason: 'no slide');
      expect(_panel, findsNothing);
    }

    testWidgets('Drawings and a notebook from the sidebar, nested ones too, '
        'change in place under it with ☰ and no ←; Drawings is titled in '
        'the hand, a notebook in its own type with ··· before S', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester);
      await pickInPlace(tester, drawings);
      expect(titled(tester), 'Drawings');
      expect(tester.widget<Text>(title).style!.fontFamily, AppFonts.hand);
      expectMenu('Drawings');
      expect(account, findsOneWidget);

      await _open(tester);
      await pickInPlace(
        tester,
        find.descendant(of: _row(work), matching: find.text('Work')),
      );
      expect(_page(work), findsOneWidget);
      expect(titled(tester), 'Work');
      expect(
        tester.widget<Text>(title).style!.fontFamily,
        isNot(AppFonts.hand),
      );
      expectMenu('Work');
      final menu = tester.getCenter(_menu).dx;
      expect(menu, lessThan(tester.getTopLeft(title).dx));
      expect(
        tester.getCenter(_more).dx,
        lessThan(tester.getCenter(account).dx),
      );
      expect(
        tester.getCenter(_more).dx,
        greaterThan(tester.getTopRight(title).dx),
      );

      await _open(tester);
      await _unfold(tester, work);
      await pickInPlace(
        tester,
        find.descendant(of: _row(clients), matching: find.text('Clients')),
      );
      expect(_page(clients), findsOneWidget);
      expectMenu('Clients, inside Work');
    });

    testWidgets("a notebook opened from its parent's page or from Notes' "
        'pinned card is one level in, with ← and no ☰, back to where it was '
        'opened from', (tester) async {
      folders.setPinned(trips.id, pinned: true);
      await _pump(tester);
      await _tap(tester, find.byKey(ValueKey('pinned-notebook-${trips.id}')));
      expect(_page(trips), findsOneWidget);
      expectBack('Trips, from Notes');
      await _tap(tester, back);
      expect(_page(trips), findsNothing);
      expect(home, findsOneWidget);

      await _openPage(tester, work);
      expectMenu('Work');
      await _tap(tester, card(clients));
      expect(_page(clients), findsOneWidget);
      expectBack('Clients, from Work');
      await _tap(tester, back);
      expect(_page(work), findsOneWidget);
      expectMenu('Work, back');
    });

    testWidgets('a notebook found from Drawings opens one level in, and ← '
        'goes back to Drawings', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _tap(tester, drawings);
      await _tap(tester, bar);
      await tester.enterText(askField, 'clients');
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.descendant(
          of: box,
          matching: find.byKey(const ValueKey('command-menu-row-Clients')),
        ),
      );
      expect(_page(clients), findsOneWidget);
      expectBack('Clients, found from Drawings');
      await _tap(tester, back);
      expect(_page(clients), findsNothing);
      expect(titled(tester), 'Drawings');
      expectMenu('Drawings, back');
    });

    testWidgets('a tap on Notes goes to All notes from Drawings, a notebook '
        'and one opened inside it', (tester) async {
      final notesTab = find.byKey(const ValueKey('bar-notes'));
      await _pump(tester);
      await _open(tester);
      await _tap(tester, drawings);
      await _tap(tester, notesTab);
      expect(home, findsOneWidget, reason: 'from Drawings');

      await _openPage(tester, work);
      await _tap(tester, notesTab);
      expect(_page(work), findsNothing);
      expect(home, findsOneWidget, reason: 'from Work');

      await _openPage(tester, work);
      await _tap(tester, card(clients));
      await _tap(tester, notesTab);
      expect(_page(clients), findsNothing);
      expect(_page(work), findsNothing);
      expect(home, findsOneWidget, reason: 'from Clients, inside Work');
      expectMenu('All notes');
    });

    testWidgets("Tasks or Calendar and back bring Notes' tab back as it was "
        'left, and a fresh start opens All notes', (tester) async {
      Future<void> away(String tab) async {
        await _tap(tester, find.byKey(ValueKey(tab)));
        await _tap(tester, find.byKey(const ValueKey('bar-notes')));
      }

      await _pump(tester);
      await _open(tester);
      await _tap(tester, drawings);
      await away('bar-tasks');
      expect(titled(tester), 'Drawings', reason: 'from Tasks');
      await away('bar-calendar');
      expect(titled(tester), 'Drawings', reason: 'from Calendar');
      expectMenu('Drawings');

      await _openPage(tester, work);
      await away('bar-calendar');
      expect(_page(work), findsOneWidget);
      expectMenu('Work');
      await _tap(tester, card(clients));
      await away('bar-tasks');
      expect(_page(clients), findsOneWidget);
      expectBack('Clients');
      await _tap(tester, back);
      expect(_page(work), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await _pump(tester);
      expect(home, findsOneWidget);
      expect(_page(work), findsNothing);
    });

    group("Android's Back", () {
      final popped = <String>[];
      setUp(() {
        popped.clear();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'SystemNavigator.pop') {
                popped.add(call.method);
              }
              return null;
            });
      });
      tearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      Future<void> backButton(WidgetTester tester) async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      testWidgets('goes back one level in, then to All notes from Drawings '
          'or a notebook, and only from All notes leaves the app', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        await _pump(tester);
        await _open(tester);
        await _tap(tester, drawings);
        await backButton(tester);
        expect(home, findsOneWidget, reason: 'from Drawings');
        expect(popped, isEmpty);

        await _openPage(tester, work);
        await _tap(tester, card(clients));
        await backButton(tester);
        expect(_page(work), findsOneWidget, reason: 'from Clients');
        expectMenu('Work');
        expect(popped, isEmpty);
        await backButton(tester);
        expect(home, findsOneWidget, reason: 'from Work');
        expect(popped, isEmpty);
        await backButton(tester);
        expect(popped, ['SystemNavigator.pop']);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    });

    testWidgets('on an iPhone a drag in from the left edge opens the sidebar '
        'on Drawings and on a notebook from it, and goes back one level in', (
      tester,
    ) async {
      Future<void> pull() async {
        await tester.dragFrom(const Offset(6, 400), const Offset(260, 0));
        await tester.pumpAndSettle();
      }

      await _pump(tester);
      await _open(tester);
      await _tap(tester, drawings);
      await pull();
      expect(_panel, findsOneWidget, reason: 'on Drawings');
      await _tap(
        tester,
        find.descendant(of: _row(work), matching: find.text('Work')),
      );
      await pull();
      expect(_panel, findsOneWidget, reason: 'on Work');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(_page(work), findsOneWidget);

      await _tap(tester, card(clients));
      expect(find.byKey(const ValueKey('edge-pull')), findsNothing);
      await tester.dragFrom(const Offset(4, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(_page(clients), findsNothing);
      expect(_page(work), findsOneWidget);
      expectMenu('Work, back');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group("a notebook's page", () {
    testWidgets('shows the notebooks inside it as cards over its notes, each '
        'opening its own page', (tester) async {
      await _pump(tester);
      await _openPage(tester, work);
      final card = find.byKey(ValueKey('page-notebook-${clients.id}'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('1 note')),
        findsOneWidget,
      );
      expect(
        tester.getRect(card).bottom,
        lessThan(tester.getRect(find.text('Acme brief').first).top),
      );
      await _tap(tester, card);
      expect(_page(clients), findsOneWidget);
    });

    testWidgets('one with none inside shows no cards', (tester) async {
      await _pump(tester);
      await _openPage(tester, trips);
      expect(find.byKey(const ValueKey('phone-notebook-cards')), findsNothing);
    });
  });

  group('Change cover', () {
    testWidgets('its colour, pattern and Kapy drawing each set the look, and '
        'Done closes it; there is no photo row yet', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('cover', trips));
      final sheet = find.byKey(const ValueKey('notebook-cover-sheet'));
      expect(sheet, findsOneWidget);
      expect(notebookColours, hasLength(10));
      for (final colour in notebookColours.keys) {
        expect(find.byKey(ValueKey('cover-colour-$colour')), findsOneWidget);
      }
      expect(notebookPatterns, hasLength(4));
      expect(notebookKapys, hasLength(3));
      for (final picture in ['plain', ...notebookPatterns, ...notebookKapys]) {
        expect(find.byKey(ValueKey('cover-picture-$picture')), findsOneWidget);
      }
      expect(find.textContaining('photo'), findsNothing);
      // Each row of choices fits across the sheet.
      for (final row in [
        notebookColours.keys.map((colour) => 'cover-colour-$colour'),
        ['plain', ...notebookPatterns].map((p) => 'cover-picture-$p'),
        notebookKapys.map((kapy) => 'cover-picture-$kapy'),
      ]) {
        final tops = {
          for (final key in row)
            tester.getRect(find.byKey(ValueKey(key))).top.round(),
        };
        expect(tops.length, lessThanOrEqualTo(2), reason: '$row');
        for (final key in row) {
          final rect = tester.getRect(find.byKey(ValueKey(key)));
          expect(rect.width, greaterThanOrEqualTo(44));
          expect(rect.width, lessThan(100));
          expect(rect.bottom, lessThanOrEqualTo(852));
        }
      }

      NotebookLook look() => folders.tree.byId(trips.id)!.look!;
      await _tap(tester, find.byKey(const ValueKey('cover-colour-moss')));
      expect(look().colour, 'moss');
      await _tap(tester, find.byKey(const ValueKey('cover-picture-waves')));
      expect(
        (look().colour, look().pattern, look().kapy),
        ('moss', 'waves', null),
      );
      await _tap(tester, find.byKey(const ValueKey('cover-picture-sleeping')));
      expect(
        (look().colour, look().pattern, look().kapy),
        ('moss', null, 'sleeping'),
      );
      await _tap(tester, find.byKey(const ValueKey('cover-picture-plain')));
      expect((look().pattern, look().kapy), (null, null));

      await _tap(tester, find.byKey(const ValueKey('notebook-cover-done')));
      expect(sheet, findsNothing);
    });
  });

  testWidgets("a toast still showing waits under the cover sheet's choices, "
      'so each still takes a tap', (tester) async {
    await _pump(tester);
    await _open(tester);
    await _hold(tester, _row(trips));
    await _tap(tester, _item('pin', trips));
    expect(find.text('Pinned to Notes'), findsOneWidget);
    await _hold(tester, _row(trips));
    await _tap(tester, _item('cover', trips));
    final toast = tester.getRect(find.byKey(const ValueKey('toast-surface')));
    for (final kapy in notebookKapys) {
      final choice = find.byKey(ValueKey('cover-picture-$kapy'));
      expect(tester.getRect(choice).overlaps(toast), isFalse, reason: kapy);
    }
    await _tap(tester, find.byKey(const ValueKey('cover-picture-standing')));
    expect(folders.tree.byId(trips.id)!.look!.kapy, 'standing');
  });

  group('Move to…', () {
    testWidgets('lists Notebooks first, then every notebook but itself and '
        'those inside it, the one it is in ticked', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(work));
      await _tap(tester, _item('move', work));
      expect(find.text('Move Work to'), findsOneWidget);
      final top = find.byKey(const ValueKey('notebook-move-top'));
      expect(top, findsOneWidget);
      expect(_moveRow(work), findsNothing);
      expect(_moveRow(clients), findsNothing);
      expect(_moveRow(trips), findsOneWidget);
      expect(
        tester.getRect(top).bottom,
        lessThanOrEqualTo(tester.getRect(_moveRow(trips)).top),
      );
      expect(find.byKey(const ValueKey('notebook-move-find')), findsNothing);
      expect(tester.getSemantics(top), isSemantics(isSelected: true));
      semantics.dispose();
    });

    testWidgets('a pick moves it there and says so; Notebooks takes it back '
        'to the top', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _unfold(tester, work);
      await _hold(tester, _row(clients));
      await _tap(tester, _item('move', clients));
      await tester.tap(_moveRow(trips));
      await tester.pump();
      expect(find.text('Moved “Clients” into “Trips”'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(clients.id)!.parentId, trips.id);

      await _hold(tester, _row(trips));
      await _tap(tester, _item('move', trips));
      expect(_moveRow(clients), findsNothing, reason: 'it is inside Trips');
      await _tap(tester, find.byKey(const ValueKey('notebook-move-cancel')));

      await _hold(tester, _row(clients));
      await _tap(tester, _item('move', clients));
      await tester.tap(find.byKey(const ValueKey('notebook-move-top')));
      await tester.pump();
      expect(find.text('Moved “Clients” to Notebooks'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(clients.id)!.parentId, isNull);
    });

    testWidgets('Undo on the Move to toast takes it back', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _unfold(tester, work);
      await _hold(tester, _row(clients));
      await _tap(tester, _item('move', clients));
      await tester.tap(_moveRow(trips));
      await tester.pump();
      expect(folders.tree.byId(clients.id)!.parentId, trips.id);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(folders.tree.byId(clients.id)!.parentId, work.id);
    });

    testWidgets('past ten notebooks it has Find a notebook, which narrows at '
        'any depth and says where each is', (tester) async {
      for (var i = 1; i <= 9; i++) {
        folders.create('Shelf $i');
      }
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('move', trips));
      final findField = find.byKey(const ValueKey('notebook-move-find'));
      expect(findField, findsOneWidget);
      await tester.enterText(findField, 'cli');
      await tester.pumpAndSettle();
      expect(_moveRow(clients), findsOneWidget);
      expect(_moveRow(work), findsNothing);
      expect(find.text('In Work'), findsOneWidget);
      await tester.enterText(findField, 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No notebook is called “zzz”'), findsOneWidget);
    });
  });

  group('Pin', () {
    testWidgets('pins it to Notes, whose Pinned shows it first, and Unpin '
        'takes it off', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await tester.tap(_item('pin', trips));
      await tester.pump();
      expect(find.text('Pinned to Notes'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.pinned, isTrue);
      await tester.tapAt(const Offset(385, 400));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      final card = find.byKey(ValueKey('pinned-notebook-${trips.id}'));
      expect(card, findsOneWidget);
      expect(
        find.byKey(const ValueKey('sidebar-pinned-heading')),
        findsOneWidget,
      );
      await _tap(tester, card);
      expect(_page(trips), findsOneWidget);

      await _tap(tester, _more);
      await tester.tap(_item('pin', trips));
      await tester.pump();
      expect(find.text('Unpinned'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.pinned, isFalse);
    });

    testWidgets('a pin past the ones Pinned shows says where it went, and '
        'notebooks still lead', (tester) async {
      store.data['notes.v1'] = [
        for (var i = 1; i <= 5; i++) _note('pin$i', 'Pin $i\nBody'),
      ];
      await notes.load();
      notes.pinAll([for (var i = 1; i <= 5; i++) 'pin$i'], pinned: true);
      await _pump(tester);
      expect(notes.pinnedNoteIds, hasLength(5));
      await _open(tester);
      await _hold(tester, _row(trips));
      await tester.tap(_item('pin', trips));
      await tester.pump();
      expect(
        find.text('Pinned. Notes shows your first five pins.'),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(385, 400));
      await tester.pumpAndSettle();
      final cards = find.byKey(const ValueKey('phone-pinned-cards'));
      expect(
        find.descendant(
          of: cards,
          matching: find.byKey(ValueKey('pinned-notebook-${trips.id}')),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<PhonePinnedCards>(cards).children.first.key,
        ValueKey('pinned-notebook-${trips.id}'),
        reason: 'notebooks first',
      );
      expect(
        tester.widget<PhonePinnedCards>(cards).children,
        hasLength(phonePinsShown),
        reason: 'five cards, a note making room for the notebook',
      );
    });
  });

  group('Add notes', () {
    testWidgets("opens today's picker, and the chosen notes land inside", (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('add', trips));
      expect(find.byKey(const ValueKey('add-notes')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('add-note-loose')));
      await _tap(tester, find.byKey(const ValueKey('add-notes-add')));
      expect(folders.tree.folderOf('loose'), trips.id);
    });
  });

  group('Delete…', () {
    test('its words count only its own notes and notebooks and say where '
        'each goes', () async {
      await notes.load();
      final all = notes.search('');
      expect(
        deleteNotebookWords(folders.tree, all, work),
        'Its note moves to Notes. Clients stays, with its notes, under '
        'Notebooks.',
      );
      expect(
        deleteNotebookWords(folders.tree, all, clients),
        'Its note moves to Work.',
      );
      folders.file(['groceries'], clients.id);
      final lisbon = folders.create('Lisbon', parentId: clients.id)!;
      expect(
        deleteNotebookWords(folders.tree, all, clients),
        'Its 2 notes and 1 notebook move to Work, with the notebook’s notes.',
      );
      expect(deleteNotebookWords(folders.tree, all, lisbon), 'It’s empty.');
      folders.create('Porto', parentId: clients.id);
      folders.file(['groceries', 'invoice'], null);
      expect(
        deleteNotebookWords(folders.tree, all, clients),
        'Its 2 notebooks move to Work, with their notes.',
      );
      expect(
        deleteNotebookWords(folders.tree, all, trips),
        'Its note moves to Notes.',
      );
    });

    test("on a computer, its toast says in two short lines where what was "
        'in it is now', () async {
      await notes.load();
      final all = notes.search('');
      expect(
        deletedNotebookWords(folders.tree, all, work),
        'Deleted “Work”. Its notes are in Notes, its notebooks in Notebooks.',
      );
      expect(
        deletedNotebookWords(folders.tree, all, clients),
        'Deleted “Clients”. Its note is in Work.',
      );
      expect(
        deletedNotebookWords(folders.tree, all, trips),
        'Deleted “Trips”. Its note is in Notes.',
      );
      folders.file(['groceries'], clients.id);
      final lisbon = folders.create('Lisbon', parentId: clients.id)!;
      expect(
        deletedNotebookWords(folders.tree, all, clients),
        'Deleted “Clients”. Its notes and notebooks are in Work.',
      );
      expect(
        deletedNotebookWords(folders.tree, all, lisbon),
        'Deleted “Lisbon”',
      );
      folders.file(['groceries', 'invoice'], null);
      folders.create('Porto', parentId: clients.id);
      expect(
        deletedNotebookWords(folders.tree, all, clients),
        'Deleted “Clients”. Its 2 notebooks are in Work.',
      );
    });

    testWidgets('asks first in plain words, then deletes it, and Undo puts '
        'it back with everything in it', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(work));
      await _tap(tester, _item('delete', work));
      expect(find.text('Delete “Work”?'), findsOneWidget);
      expect(
        find.text(
          'Its note moves to Notes. Clients stays, with its notes, under '
          'Notebooks.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('notebook-delete-confirm')));
      await tester.pump();
      expect(find.text('Deleted “Work”'), findsOneWidget);
      expect(folders.tree.byId(work.id), isNull);
      expect(folders.tree.byId(clients.id)!.parentId, isNull);
      expect(folders.tree.folderOf('brief'), isNull);
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byKey(const ValueKey('toast-action')));
      await tester.pumpAndSettle();
      expect(folders.tree.byId(work.id), isNotNull);
      expect(folders.tree.byId(clients.id)!.parentId, work.id);
      expect(folders.tree.folderOf('brief'), work.id);
    });

    testWidgets('Cancel leaves it', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _hold(tester, _row(trips));
      await _tap(tester, _item('delete', trips));
      await _tap(tester, find.text('Cancel'));
      expect(folders.tree.byId(trips.id), isNotNull);
    });

    testWidgets('deleting the notebook open takes its page up to the one it '
        'sat in', (tester) async {
      await _pump(tester);
      await _openPage(tester, work);
      await _tap(tester, find.byKey(ValueKey('page-notebook-${clients.id}')));
      await _tap(tester, _more);
      await _tap(tester, _item('delete', clients));
      expect(find.text('Its note moves to Work.'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('notebook-delete-confirm')));
      expect(_page(work), findsOneWidget);
    });

    testWidgets('deleting a notebook opened one level in from the page of '
        "one the sidebar picked goes back to that page, with ☰ and no ← "
        '(KAP-1046)', (tester) async {
      final back = find.byKey(const ValueKey('page-back'));
      await _pump(tester);
      await _openPage(tester, work);
      expect(_menu, findsOneWidget);
      await _tap(tester, find.byKey(ValueKey('page-notebook-${clients.id}')));
      expect(back, findsOneWidget);
      await _tap(tester, _more);
      await _tap(tester, _item('delete', clients));
      await _tap(tester, find.byKey(const ValueKey('notebook-delete-confirm')));
      expect(_page(work), findsOneWidget);
      expect(back, findsNothing, reason: "Work took Notes' place");
      expect(_menu, findsOneWidget);
    });

    testWidgets('deleting a notebook found from Drawings goes back to '
        'Drawings, where it was opened from (KAP-1046)', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _tap(tester, find.byKey(const ValueKey('sidebar-place-drawings')));
      await _tap(tester, find.byKey(const ValueKey('kapy-ask-bar')));
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ask-field')),
        'trips',
      );
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('kapy-ask-box')),
          matching: find.byKey(const ValueKey('command-menu-row-Trips')),
        ),
      );
      expect(_page(trips), findsOneWidget);
      await _tap(tester, _more);
      await _tap(tester, _item('delete', trips));
      await _tap(tester, find.byKey(const ValueKey('notebook-delete-confirm')));
      expect(_page(trips), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('phone-list-title')))
            .data,
        'Drawings',
      );
    });
  });

  group('dragging a notebook', () {
    testWidgets('held and moved, its menu goes and it follows the finger; '
        'let go at the top of a row it takes that place, written to order', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester);
      expect(folders.tree.top.map((f) => f.name), ['Trips', 'Work']);
      final gesture = await _lift(tester, _row(work), by: const Offset(0, -14));
      expect(_item('open', work), findsNothing);
      expect(find.byKey(const ValueKey('sidebar-drag-card')), findsOneWidget);
      await gesture.moveTo(
        tester.getRect(_row(trips)).topCenter + const Offset(0, 4),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('sidebar-drop-line')), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(folders.tree.top.map((f) => f.name), ['Work', 'Trips']);
      expect(folders.tree.byId(work.id)!.order, 1);
      expect(folders.tree.byId(trips.id)!.order, 2);
      expect(find.textContaining('Moved “'), findsNothing);
      expect(_panel, findsOneWidget);
    });

    testWidgets('let go across the middle of a row it goes inside, last, '
        'and says so', (tester) async {
      await _pump(tester);
      await _open(tester);
      final gesture = await _lift(tester, _row(trips));
      await gesture.moveTo(tester.getCenter(_row(work)));
      await tester.pump();
      expect(find.byKey(const ValueKey('sidebar-drop-line')), findsNothing);
      await gesture.up();
      await tester.pump();
      expect(find.text('Moved “Trips” into “Work”'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.parentId, work.id);
      expect(folders.tree.childrenOf(work.id).map((f) => f.name), [
        'Clients',
        'Trips',
      ]);
      expect(prefs.openFolders, contains(work.id));
    });

    testWidgets('the hold is felt once, each new place as a selection tick, '
        'and letting go as a light tap', (tester) async {
      await _pump(tester);
      await _open(tester);
      final felt = listenForHaptics();
      final gesture = await _lift(tester, _row(trips));
      expect(felt.first, Felt.medium);
      await gesture.moveTo(tester.getCenter(_row(work)));
      await tester.pump();
      expect(felt.skip(1), isNotEmpty, reason: 'Work took it');
      expect(felt.skip(1), everyElement(Felt.selection));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(folders.tree.byId(trips.id)!.parentId, work.id);
      expect(felt.last, Felt.light);
      expect(felt.where((each) => each == Felt.medium), hasLength(1));
      expect(felt.where((each) => each == Felt.light), hasLength(1));
    });

    testWidgets('Undo on its toast puts it back where it was, in its old '
        'place among its neighbours', (tester) async {
      await _pump(tester);
      await _open(tester);
      final before = folders.tree.top.map((f) => f.name).toList();
      final gesture = await _lift(tester, _row(work));
      await gesture.moveTo(tester.getCenter(_row(trips)));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(find.text('Moved “Work” into “Trips”'), findsOneWidget);
      expect(folders.tree.byId(work.id)!.parentId, trips.id);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(folders.tree.byId(work.id)!.parentId, isNull);
      expect(folders.tree.top.map((f) => f.name), before);
    });

    testWidgets('let go at the foot of a row it goes after it', (tester) async {
      await _pump(tester);
      await _open(tester);
      final gesture = await _lift(tester, _row(trips));
      await gesture.moveTo(
        tester.getRect(_row(work)).bottomCenter - const Offset(0, 4),
      );
      await tester.pump();
      final line = find.byKey(const ValueKey('sidebar-drop-line'));
      expect(line, findsOneWidget);
      expect(
        tester.getRect(line).center.dy,
        moreOrLessEquals(tester.getRect(_row(work)).bottom, epsilon: 2),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(folders.tree.top.map((f) => f.name), ['Work', 'Trips']);
    });

    testWidgets("it can't go into itself or a notebook inside it", (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester);
      await _unfold(tester, work);
      await _carry(tester, _row(work), () => tester.getCenter(_row(clients)));
      expect(folders.tree.byId(work.id)!.parentId, isNull);
      expect(folders.tree.byId(clients.id)!.parentId, work.id);
      await _carry(tester, _row(work), () => tester.getCenter(_row(work)));
      expect(folders.tree.byId(work.id)!.parentId, isNull);
      expect(find.textContaining('Moved “'), findsNothing);
    });

    testWidgets('one inside another, let go beside a top one, comes out to '
        'the top and says so', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _unfold(tester, work);
      final gesture = await _lift(tester, _row(clients));
      await gesture.moveTo(
        tester.getRect(_row(trips)).bottomCenter - const Offset(0, 4),
      );
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(find.text('Moved “Clients” to Notebooks'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.byId(clients.id)!.parentId, isNull);
      expect(folders.tree.top.map((f) => f.name), ['Trips', 'Clients', 'Work']);
    });

    testWidgets('in the grid, a cover let go at the left of another goes '
        'before it', (tester) async {
      await _pump(tester, grid: true);
      await _open(tester);
      await _carry(
        tester,
        _cover(work),
        () => tester.getRect(_cover(trips)).centerLeft + const Offset(6, 0),
      );
      expect(folders.tree.top.map((f) => f.name), ['Work', 'Trips']);
    });
  });

  group('carrying a note', () {
    testWidgets('a note held and moved onto ☰ springs the sidebar open, and '
        'let go on a notebook it goes in, the sidebar closing behind it', (
      tester,
    ) async {
      await _pump(tester);
      final gesture = await _lift(
        tester,
        find.text('Groceries').first,
        by: const Offset(14, 0),
      );
      expect(find.byKey(const ValueKey('note-lift-card')), findsOneWidget);
      expect(find.text('Oat milk'), findsWidgets);
      await gesture.moveTo(tester.getCenter(_menu.first));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('sidebar-menu-springing')),
        findsOneWidget,
      );
      expect(_panel, findsNothing);
      await tester.pump(SidebarMenuButton.spring);
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      await gesture.moveTo(tester.getCenter(_row(trips)));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      // Filed as today's Move to files it, with its words and its Undo.
      expect(find.text('Moved to “Trips”'), findsOneWidget);
      expect(folders.tree.folderOf('groceries'), trips.id);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(find.byKey(const ValueKey('note-lift-card')), findsNothing);
    });

    testWidgets('a carried note is felt at the hold, over each notebook, and '
        'on landing; let go nowhere, it lands without a tap', (tester) async {
      await _pump(tester);
      final felt = listenForHaptics();
      var gesture = await _lift(
        tester,
        find.text('Groceries').first,
        by: const Offset(14, 0),
      );
      expect(felt, [Felt.medium]);
      await gesture.moveTo(tester.getCenter(_menu.first));
      await tester.pump(SidebarMenuButton.spring);
      await tester.pumpAndSettle();
      await gesture.moveTo(tester.getCenter(_row(trips)));
      await tester.pump();
      expect(felt, [Felt.medium, Felt.selection]);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(folders.tree.folderOf('groceries'), trips.id);
      expect(felt, [Felt.medium, Felt.selection, Felt.light]);

      felt.clear();
      gesture = await _lift(
        tester,
        find.text('Groceries').first,
        by: const Offset(14, 0),
      );
      await gesture.moveTo(const Offset(200, 500));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(felt, [Felt.medium]);
    });

    testWidgets('moved off ☰ before the spring, nothing opens; let go '
        'nowhere, it stays where it was', (tester) async {
      await _pump(tester);
      final gesture = await _lift(
        tester,
        find.text('Groceries').first,
        by: const Offset(14, 0),
      );
      await gesture.moveTo(tester.getCenter(_menu.first));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.moveTo(const Offset(200, 500));
      await tester.pump(SidebarMenuButton.spring);
      expect(_panel, findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(folders.tree.folderOf('groceries'), isNull);
      expect(find.byKey(const ValueKey('note-lift-card')), findsNothing);
    });

    testWidgets('a lifted note the system takes the finger from goes back '
        'where it was, with no menu', (tester) async {
      await _pump(tester);
      final gesture = await _lift(
        tester,
        find.text('Groceries').first,
        by: const Offset(14, 0),
      );
      expect(find.byKey(const ValueKey('note-lift-card')), findsOneWidget);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-lift-card')), findsNothing);
      expect(NoteLift.carrying.value, isNull);
      expect(folders.tree.folderOf('groceries'), isNull);
      expect(find.text('Open'), findsNothing);
    });

    testWidgets('one let go on the notebook it is in says so', (tester) async {
      await _pump(tester);
      await _openPage(tester, trips);
      final gesture = await _lift(
        tester,
        find.text('Lisbon').first,
        by: const Offset(14, 0),
      );
      await gesture.moveTo(tester.getCenter(_menu.first));
      await tester.pump(SidebarMenuButton.spring);
      await tester.pumpAndSettle();
      await gesture.moveTo(tester.getCenter(_row(trips)));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(find.text('Already in Trips'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(folders.tree.folderOf('lisbon'), trips.id);
    });
  });
}
