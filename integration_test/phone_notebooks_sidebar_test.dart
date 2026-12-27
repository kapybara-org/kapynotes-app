// The Notebooks sidebar (KAP-1004) end to end on a real phone or simulator,
// filmed for a person to watch as build/screenshots/notebooks-sidebar.mp4:
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_notebooks_sidebar_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// One take over made-up notebooks: the sidebar pulled in from the edge (☰ on
// Android, where system Back closes it first), Work opened with its own
// notebooks as cards, Recipes dragged into Home, Home given a Kapy cover,
// Recipes deleted and put back with Undo, and a tap on the page closing it.
// Each scene's state is checked, so the take is also a Phones check.
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/toast.dart' show Toast;
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';
import 'sharing_support.dart' show pumpUntil, shown;
import 'touches.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-notebooks-sidebar-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Wed 19 Nov 2025, 9:41.
final _now = DateTime(2025, 11, 19, 9, 41);

/// Each note, and the notebook it is filed in.
const _notes = {
  'acme': ('Acme kickoff\nScope, dates and the first invoice', 'Clients'),
  'roadmap': ('Roadmap\nExport, search and widgets this quarter', 'Product'),
  'boiler': ('Boiler service\nBook before the cold sets in', 'Home'),
  'piranesi': ('Piranesi\nThe house with its halls and tides', 'Reading'),
  'lisbon': ('Lisbon\nFlights on the 4th, the Alfama flat', 'Lisbon'),
  'shakshuka': ('Shakshuka\nPeppers, tomatoes, six eggs', 'Recipes'),
  'wednesday': ('Wednesday\nA long walk by the river', 'Journal'),
};

void main() {
  offlineBinding();

  testWidgets(
    'the Notebooks sidebar opens, files, covers, deletes and '
    'closes',
    notebooksSidebarFilm,
  );
}

/// The take, apart from its binding, so a widget test can run it as well.
Future<void> notebooksSidebarFilm(WidgetTester tester) async {
  final store = _MemoryStore();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  var i = 0;
  store.data['notes.v1'] = [
    for (final MapEntry(key: id, value: (body, _)) in _notes.entries)
      {
        'id': id,
        'body': body,
        'createdAt': _now
            .subtract(Duration(hours: 3 * ++i))
            .millisecondsSinceEpoch,
        'updatedAt': _now
            .subtract(Duration(hours: 3 * i))
            .millisecondsSinceEpoch,
      },
  ];
  final prefs = LayoutPrefs(store)..load();
  final notes = NotesStore(store, now: () => _now);
  final folders = FolderStore(store, now: () => _now);
  await notes.load();
  await folders.load();
  Folder make(String name, String colour, {Folder? inside, String? pattern}) {
    final folder = folders.create(name, parentId: inside?.id)!;
    folders.setLook(folder.id, NotebookLook(colour, pattern: pattern));
    return folder;
  }

  final work = make('Work', 'slate');
  final clients = make('Clients', 'sea', inside: work);
  final product = make('Product', 'lilac', inside: work);
  final home = make('Home', 'sage', pattern: 'dots');
  final reading = make('Reading', 'wheat', pattern: 'stripes');
  final trips = make('Trips', 'peach');
  final lisbon = make('Lisbon', 'rose', inside: trips);
  final recipes = make('Recipes', 'moss');
  final journal = make('Journal', 'stone');
  final byName = {
    for (final folder in [
      work,
      clients,
      product,
      home,
      reading,
      trips,
      lisbon,
      recipes,
      journal,
    ])
      folder.name: folder,
  };
  for (final MapEntry(key: id, value: (_, place)) in _notes.entries) {
    folders.file([id], byName[place]!.id);
  }

  await tester.pumpWidget(
    Touches(
      child: KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        folders: folders,
      ),
    ),
  );
  await tester.pumpAndSettle(const Duration(seconds: 1));
  FocusManager.instance.primaryFocus?.unfocus();
  final back = find.byKey(const ValueKey('note-back'));
  if (back.evaluate().isNotEmpty) {
    await tester.tap(back);
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(ValueKey(value));
  Finder row(Folder folder) => key('sidebar-notebook-${folder.id}');
  Folder now(Folder folder) => folders.tree.byId(folder.id)!;
  final panel = key('sidebar-panel');
  final menu = key('sidebar-menu');
  final notesHome = key('home-title-notes');

  /// A beat for a person watching to see what just happened.
  Future<void> beat([int ms = 1000]) async {
    await tester.pump(Duration(milliseconds: ms));
    await tester.pumpAndSettle();
  }

  /// A finger's press, held long enough for the film to show it.
  Future<void> press(Finder finder) async {
    final finger = await tester.startGesture(tester.getCenter(finder));
    await tester.pump(const Duration(milliseconds: 160));
    await finger.up();
    await tester.pumpAndSettle();
  }

  /// A hold on [finder] until it lifts, then a move past the lift.
  Future<TestGesture> lift(Finder finder) async {
    final finger = await tester.startGesture(tester.getCenter(finder));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 250));
    await finger.moveBy(const Offset(0, 14));
    await tester.pump(const Duration(milliseconds: 100));
    return finger;
  }

  /// A hold on [finder], let go in place, which offers its menu.
  Future<void> hold(Finder finder) async {
    final finger = await tester.startGesture(tester.getCenter(finder));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 250));
    await finger.up();
    await tester.pumpAndSettle();
  }

  /// A beat with a toast up. On a device a toast's lifetime is an
  /// animation, which pumpAndSettle would run all the way out, so this waits
  /// on the real clock with [text] showing whole, then lets the toast go as
  /// its time running out does.
  Future<void> toastBeat(Finder text, [int ms = 1000]) async {
    await pumpUntil(tester, () => shown(tester, text));
    expect(text, findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump();
  }

  /// The finger carried from where it is to [to], over about [ms].
  Future<void> carry(TestGesture finger, Offset from, Offset to, int ms) async {
    const steps = 20;
    for (var step = 1; step <= steps; step++) {
      await finger.moveTo(Offset.lerp(from, to, step / steps)!);
      await tester.pump(Duration(milliseconds: ms ~/ steps));
    }
  }

  expect(
    await deviceAction('record:notebooks-sidebar'),
    anyOf(isNull, startsWith('no host')),
  );
  addTearDown(() => deviceAction('record-stop'));
  expect(notesHome, findsOneWidget);
  expect(panel, findsNothing);
  await beat(1200);

  // 1. On Notes, the sidebar comes in over the still page: from the left
  // edge on an iPhone, from ☰ on Android, where system Back closes it first.
  final page = tester.getRect(notesHome);
  if (AppPlatform.isAndroid) {
    await press(menu);
    expect(panel, findsOneWidget);
    await beat();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(panel, findsNothing, reason: 'Back closes the sidebar first');
    expect(notesHome, findsOneWidget);
    await beat(600);
    await press(menu);
  } else {
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final start = Offset(6, size.height * 0.45);
    final finger = await tester.startGesture(start);
    await carry(finger, start, start + const Offset(280, 6), 360);
    await finger.up();
    await tester.pumpAndSettle();
  }
  expect(panel, findsOneWidget);
  expect(tester.getRect(notesHome), page, reason: 'the page stays still');
  await beat();

  // 2. Work opens on its page, its own notebooks as cards, the sidebar shut.
  await press(find.descendant(of: row(work), matching: find.text('Work')));
  expect(panel, findsNothing);
  expect(key('phone-folder-${work.id}'), findsOneWidget);
  for (final inside in [clients, product]) {
    expect(key('page-notebook-${inside.id}'), findsOneWidget);
  }
  await beat(1200);

  // 3. ☰, then Recipes held and dragged into Home.
  await press(menu);
  expect(panel, findsOneWidget);
  await beat(600);
  final from = tester.getCenter(row(recipes));
  final finger = await lift(row(recipes));
  expect(key('sidebar-drag-card'), findsOneWidget);
  await carry(
    finger,
    from + const Offset(0, 14),
    tester.getCenter(row(home)),
    700,
  );
  await tester.pump(const Duration(milliseconds: 300));
  await finger.up();
  await toastBeat(find.text('Moved “Recipes” into “Home”'), 1200);
  Toast.debugTimeUp();
  await tester.pumpAndSettle();
  expect(now(recipes).parentId, home.id);
  expect(row(recipes), findsOneWidget, reason: 'Home unfolds to show it');

  // 4. Home held: Change cover, a Kapy picture, Done.
  await hold(row(home));
  expect(key('notebook-cover-${home.id}'), findsOneWidget);
  await beat(600);
  await press(key('notebook-cover-${home.id}'));
  expect(key('notebook-cover-sheet'), findsOneWidget);
  await beat(600);
  await press(key('cover-picture-standing'));
  expect(now(home).look, const NotebookLook('sage', kapy: 'standing'));
  await beat();
  await press(key('notebook-cover-done'));
  expect(key('notebook-cover-sheet'), findsNothing);
  expect(panel, findsOneWidget);
  await beat();

  // 5. Recipes held: Delete…, then Undo on the toast puts it back.
  await hold(row(recipes));
  await beat(500);
  await press(key('notebook-delete-${recipes.id}'));
  expect(find.text('Delete “Recipes”?'), findsOneWidget);
  expect(find.text('Its note moves to Home.'), findsOneWidget);
  await beat();
  final confirm = await tester.startGesture(
    tester.getCenter(key('notebook-delete-confirm')),
  );
  await tester.pump(const Duration(milliseconds: 160));
  await confirm.up();
  expect(folders.tree.byId(recipes.id), isNull);
  expect(folders.tree.folderOf('shakshuka'), home.id);
  await toastBeat(find.text('Deleted “Recipes”'));
  await press(key('toast-action'));
  expect(folders.tree.byId(recipes.id)?.parentId, home.id);
  expect(folders.tree.folderOf('shakshuka'), recipes.id);
  expect(row(recipes), findsOneWidget);
  await beat(1200);

  // 6. A tap on the page beside it closes it.
  final opened = tester.getRect(panel);
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(opened.right, lessThan(size.width - 40));
  final tap = await tester.startGesture(
    Offset((opened.right + size.width) / 2, size.height * 0.4),
  );
  await tester.pump(const Duration(milliseconds: 160));
  await tap.up();
  await tester.pumpAndSettle();
  expect(panel, findsNothing);
  expect(key('phone-folder-${work.id}'), findsOneWidget);
  await beat(1200);

  expect(
    await deviceAction('record-stop'),
    anyOf(isNull, startsWith('no host')),
  );
  expect(tester.takeException(), isNull);
}
