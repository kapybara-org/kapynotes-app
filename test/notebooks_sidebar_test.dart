import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/iconography.dart';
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
import 'package:kapy_notes/ui/notebooks_sidebar.dart' show SidebarPaper;
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:kapy_notes/ui/spaces_rail.dart' show PhoneSpaces, PhoneTab;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';
import 'support/offered_name.dart';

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
final _dim = find.byKey(const ValueKey('sidebar-dim'));
final _home = find.byKey(const ValueKey('home-title-notes'));

Finder _row(Folder folder) =>
    find.byKey(ValueKey('sidebar-notebook-${folder.id}'));
Finder _cover(Folder folder) =>
    find.byKey(ValueKey('sidebar-cover-${folder.id}'));
Finder _page(Folder folder) =>
    find.byKey(ValueKey('phone-folder-${folder.id}'));
Finder _name(Folder folder) =>
    find.descendant(of: _row(folder), matching: find.text(folder.name));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(393, 852),
  double textScale = 1,
  bool disableAnimations = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  if (disableAnimations) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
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
  // A phone opens on a note's page; the lists are under it.
  final back = find.byKey(const ValueKey('note-back'));
  if (back.evaluate().isNotEmpty) await _tap(tester, back);
}

Future<void> _open(WidgetTester tester) async {
  await _tap(tester, _menu);
  expect(_panel, findsOneWidget);
}

PhoneTab _lit(WidgetTester tester) =>
    tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab;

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

  group('opening', () {
    testWidgets('☰ opens it on Notes, Tasks, Calendar and inside a notebook, '
        'named Notebooks', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      expect(_panel, findsNothing);
      expect(tester.getSemantics(_menu).label.trim(), 'Notebooks');
      expect(tester.getSize(_menu), const Size(44, 44));
      await _open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      for (final tab in ['bar-tasks', 'bar-calendar']) {
        await _tap(tester, find.byKey(ValueKey(tab)));
        expect(_menu, findsOneWidget, reason: tab);
        await _open(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_panel, findsNothing, reason: tab);
      }

      await _tap(tester, find.byKey(const ValueKey('bar-notes')));
      await _open(tester);
      await _tap(tester, _name(trips));
      expect(_page(trips), findsOneWidget);
      expect(_menu, findsOneWidget, reason: 'a notebook takes Notes\' place');
      expect(find.byKey(const ValueKey('page-back')), findsNothing);
      await _open(tester);
      semantics.dispose();
    });

    testWidgets(
      "a row opens its notebook's page in Notes' place and closes the "
      'sidebar, which then marks where you are',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _pump(tester);
        await _open(tester);
        expect(
          tester.getSemantics(_row(trips)),
          isSemantics(isButton: true, isSelected: false),
        );
        await _tap(tester, _name(trips));
        expect(_panel, findsNothing);
        expect(_page(trips), findsOneWidget);
        expect(find.text('Lisbon'), findsOneWidget);
        expect(_lit(tester), PhoneTab.notes);

        await _open(tester);
        expect(
          tester.getSemantics(_row(trips)),
          isSemantics(isButton: true, isSelected: true),
        );
        expect(
          tester.getSemantics(_row(work)),
          isSemantics(isButton: true, isSelected: false),
        );
        semantics.dispose();
      },
    );

    testWidgets('All notes, Shared and Drawings are places at the top, and '
        'All notes is where Home is', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      await _open(tester);
      final all = find.byKey(const ValueKey('sidebar-place-allNotes'));
      final drawings = find.byKey(const ValueKey('sidebar-place-drawings'));
      expect(tester.getSemantics(all), isSemantics(isSelected: true));
      expect(tester.getRect(all).top, lessThan(tester.getRect(drawings).top));
      expect(
        tester.getRect(drawings).bottom,
        lessThan(tester.getRect(_row(work)).top),
      );
      await _tap(tester, drawings);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('phone-list-title')))
            .data,
        'Drawings',
      );
      // A place takes Notes' place, with ☰ and no ← (KAP-1046); Notes in
      // the bar goes back to All notes.
      expect(_menu, findsOneWidget);
      expect(find.byKey(const ValueKey('page-back')), findsNothing);
      await _tap(tester, find.byKey(const ValueKey('bar-notes')));
      expect(_home, findsOneWidget);
      await _open(tester);
      expect(tester.getSemantics(all), isSemantics(isSelected: true));
      await _tap(tester, find.byKey(const ValueKey('sidebar-place-allNotes')));
      expect(_home, findsOneWidget);
      semantics.dispose();
    });
  });

  group('gestures', () {
    testWidgets('on an iPhone a drag in from the left 20 pt opens it on '
        'Notes, Tasks and Calendar, and wins over the week strip', (
      tester,
    ) async {
      await _pump(tester);
      final edge = find.byKey(const ValueKey('edge-pull'));
      expect(tester.getSize(edge).width, 20);

      Future<void> pull(double y) async {
        await tester.dragFrom(Offset(8, y), const Offset(260, 0));
        await tester.pumpAndSettle();
        expect(_panel, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_panel, findsNothing);
      }

      await pull(400);
      expect(_lit(tester), PhoneTab.notes);
      await _tap(tester, find.byKey(const ValueKey('bar-tasks')));
      await pull(400);
      expect(_lit(tester), PhoneTab.tasks, reason: "the tab doesn't turn");

      await _tap(tester, find.byKey(const ValueKey('bar-calendar')));
      final week = find.byKey(const ValueKey('phone-calendar-week'));
      final days = [
        for (final element
            in find
                .descendant(
                  of: week,
                  matching: find.byWidgetPredicate(
                    (widget) =>
                        widget.key is ValueKey<String> &&
                        (widget.key! as ValueKey<String>).value.startsWith(
                          'phone-calendar-day-',
                        ),
                  ),
                )
                .evaluate())
          element.widget.key,
      ];
      expect(days, isNotEmpty);
      await pull(tester.getCenter(week).dy);
      expect(_lit(tester), PhoneTab.calendar);
      for (final key in days) {
        expect(find.byKey(key!), findsOneWidget, reason: 'the week stays');
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('on an iPhone a finger drawn in from the edge, a step each '
        'frame, brings the sidebar all the way in', (tester) async {
      await _pump(tester);
      const start = Offset(6, 400);
      final finger = await tester.startGesture(start);
      for (var step = 1; step <= 20; step++) {
        await finger.moveTo(start + Offset(14.0 * step, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      expect(tester.getRect(_panel).left, 0, reason: 'it opens whole');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("on an iPhone a notebook's page from the sidebar opens it "
        "from its edge too, as it takes Notes' place (KAP-1046)", (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester);
      await _tap(tester, _name(trips));
      expect(find.byKey(const ValueKey('edge-pull')), findsOneWidget);
      await tester.dragFrom(const Offset(4, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_page(trips), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("on Android ☰ opens it everywhere, a swipe right opens it "
        "only on Notes, and Back closes it before anything else", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      await _pump(tester);
      expect(find.byKey(const ValueKey('edge-pull')), findsNothing);

      await tester.drag(
        find.widgetWithText(NoteRow, 'Groceries'),
        const Offset(260, 0),
      );
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(_home, findsOneWidget, reason: 'Back only closed the sidebar');

      await _tap(tester, find.byKey(const ValueKey('bar-tasks')));
      await tester.drag(
        find.byKey(const ValueKey('home-title-tasks')),
        const Offset(260, 0),
      );
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(_lit(tester), PhoneTab.notes, reason: 'a swipe right turns tabs');

      await _open(tester);
      await _tap(tester, _name(trips));
      await _open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(_page(trips), findsOneWidget, reason: 'the page stays');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_page(trips), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('closing', () {
    testWidgets('a tap on the page beside it or a drag left closes it, and '
        'the page under it never moves', (tester) async {
      await _pump(tester);
      final under = tester.getRect(_home);
      await _open(tester);
      expect(tester.getRect(_home), under);
      await tester.tapAt(const Offset(380, 400));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);

      await _open(tester);
      await tester.drag(_panel, const Offset(-240, 0));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);

      await _open(tester);
      await tester.drag(_dim, const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(tester.getRect(_home), under);
    });

    testWidgets('a short drag left springs back open', (tester) async {
      await _pump(tester);
      await _open(tester);
      final gesture = await tester.startGesture(const Offset(200, 500));
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 500));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      expect(tester.getTopLeft(_panel).dx, 0);
    });

    testWidgets('the spiral is drawing only: no node for a screen reader and '
        'nothing to touch', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      await _open(tester);
      final spiral = find.byKey(const ValueKey('sidebar-spiral'));
      expect(spiral, findsOneWidget);
      expect(spiral.hitTestable(), findsNothing);
      expect(
        find.ancestor(of: spiral, matching: find.byType(ExcludeSemantics)),
        findsWidgets,
      );
      final rect = tester.getRect(spiral);
      expect(rect.left, 0, reason: "down the panel's left edge");
      await tester.tapAt(Offset(rect.center.dx, rect.top + 40));
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget, reason: 'the loop takes no tap');
      semantics.dispose();
    });
  });

  group('size', () {
    for (final (width, expected, full) in const [
      (430.0, 333.0, false),
      (375.0, 278.0, false),
      (320.0, 320.0, true),
    ]) {
      testWidgets('at $width pt it is ${expected.toInt()} wide'
          '${full ? ', the whole screen, with ✕ to close it' : ''}', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await _pump(tester, size: Size(width, 852));
        await _open(tester);
        expect(tester.getSize(_panel).width, expected);
        final close = find.byKey(const ValueKey('sidebar-close'));
        if (!full) {
          expect(close, findsNothing);
          expect(tester.getSize(_dim).width, width);
          return semantics.dispose();
        }
        expect(tester.getSize(close), const Size(44, 44));
        expect(tester.getSemantics(close).label, 'Close sidebar');
        await _tap(tester, close);
        expect(_panel, findsNothing);
        semantics.dispose();
      });
    }

    testWidgets("✕ draws in the paper's icon colour, light and dark", (
      tester,
    ) async {
      Color? cross() => tester
          .widget<KapyIcon>(
            find.descendant(
              of: find.byKey(const ValueKey('sidebar-close')),
              matching: find.byType(KapyIcon),
            ),
          )
          .color;
      await _pump(tester, size: const Size(320, 852));
      await _open(tester);
      expect(cross(), SidebarPaper.light.icon);
      expect(SidebarPaper.light.icon, const Color(0xFF525252));

      prefs.appearance = AppearanceMode.dark;
      await tester.pumpAndSettle();
      expect(cross(), SidebarPaper.dark.icon);
      expect(SidebarPaper.dark.icon, const Color(0xFFA8A8A8));
    });

    testWidgets('at the accessibility text sizes it takes the whole screen, '
        'with ✕, and every row still fits', (tester) async {
      await _pump(tester, size: const Size(430, 932), textScale: 2);
      await _open(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(_panel).width, 430);
      expect(find.byKey(const ValueKey('sidebar-close')), findsOneWidget);
      for (final target in [
        find.byKey(const ValueKey('sidebar-place-allNotes')),
        _row(work),
        find.byKey(ValueKey('sidebar-fold-${work.id}')),
      ]) {
        expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
      }
    });

    testWidgets('at the largest standard text size the list and grid switch '
        'moves up beside Notebooks', (tester) async {
      final label = find.byKey(const ValueKey('sidebar-notebooks-label'));
      final switcher = find.byKey(const ValueKey('sidebar-view-switch'));
      await _pump(tester);
      await _open(tester);
      expect(
        tester.getRect(switcher).top,
        greaterThan(tester.getRect(_row(trips)).bottom),
        reason: 'at the foot',
      );
      await tester.pumpWidget(const SizedBox());

      await _pump(tester, textScale: 1.35);
      await _open(tester);
      expect(tester.takeException(), isNull);
      expect(
        tester.getCenter(switcher).dy,
        moreOrLessEquals(tester.getCenter(label).dy, epsilon: 12),
      );
    });

    testWidgets('a long name takes two lines, then ends in …', (tester) async {
      final long = folders.create(
        'Everything for the house move in spring, boxes, vans and keys',
      )!;
      await _pump(tester);
      await _open(tester);
      final text = tester.widget<Text>(_name(long));
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      final paragraph = tester.renderObject<RenderParagraph>(_name(long));
      expect(paragraph.didExceedMaxLines, isTrue);
      expect(tester.getSize(_name(long)).height, greaterThan(30));
    });
  });

  group('motion', () {
    testWidgets('it slides in from the left over a dim that fades with it, '
        'in about 300 ms', (tester) async {
      await _pump(tester);
      await tester.tap(_menu);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final moving = tester.getTopLeft(_panel).dx;
      expect(moving, lessThan(0), reason: 'still sliding in');
      expect(moving, greaterThan(-tester.getSize(_panel).width - 20));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.getTopLeft(_panel).dx, 0);
    });

    testWidgets('under Reduce Motion it fades in place instead', (
      tester,
    ) async {
      await _pump(tester, disableAnimations: true);
      await tester.tap(_menu);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getTopLeft(_panel).dx, 0, reason: 'no slide');
      List<double> fades() => [
        for (final fade in tester.widgetList<Opacity>(
          find.ancestor(of: _panel, matching: find.byType(Opacity)),
        ))
          fade.opacity,
      ];
      expect(fades().where((opacity) => opacity > 0 && opacity < 1), [
        isNotNull,
      ]);
      await tester.pumpAndSettle();
      expect(fades(), everyElement(1));
      expect(tester.getTopLeft(_panel).dx, 0);
    });
  });

  group('notebooks', () {
    testWidgets('a row reads its name, its notes, its own notebooks inside '
        'and whether they are folded; its arrow is 44 pt and unfolds them', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester);
      await _open(tester);
      expect(
        tester.getSemantics(_row(work)).label,
        'Work, 2 notes, has notebooks inside, folded',
        reason: "a parent's count takes in its notebooks' notes",
      );
      expect(tester.getSemantics(_row(trips)).label, 'Trips, 1 note');
      expect(_row(clients), findsNothing);

      final arrow = find.byKey(ValueKey('sidebar-fold-${work.id}'));
      expect(tester.getSize(arrow), const Size(44, 44));
      expect(tester.getSemantics(arrow).label, 'Unfold Work');
      expect(
        tester.getRect(arrow).left,
        greaterThan(tester.getRect(_name(work)).right - 1),
        reason: 'the arrow comes after the name',
      );
      await _tap(tester, arrow);
      expect(_row(clients), findsOneWidget);
      expect(
        tester.getSemantics(_row(work)).label,
        'Work, 2 notes, has notebooks inside, unfolded',
      );
      expect(
        tester.getTopLeft(_name(clients)).dx,
        greaterThan(tester.getTopLeft(_name(work)).dx),
        reason: 'inside, indented',
      );
      expect(prefs.openFolders, contains(work.id));
      semantics.dispose();
    });

    testWidgets('list or grid, from the foot, is remembered', (tester) async {
      await _pump(tester);
      await _open(tester);
      expect(_cover(trips), findsNothing);
      await _tap(tester, find.byKey(const ValueKey('sidebar-view-grid')));
      expect(_cover(trips), findsOneWidget);
      expect(_row(trips), findsNothing);
      expect(prefs.notebooksGrid, isTrue);

      // A launch reads it back.
      await tester.pumpWidget(const SizedBox());
      prefs = LayoutPrefs(store);
      await _pump(tester);
      await _open(tester);
      expect(_cover(trips), findsOneWidget);
      await _tap(tester, _cover(trips));
      expect(_page(trips), findsOneWidget);
      expect(_panel, findsNothing);

      await _open(tester);
      await _tap(tester, find.byKey(const ValueKey('sidebar-view-list')));
      expect(_row(trips), findsOneWidget);
      expect(prefs.notebooksGrid, isFalse);
    });

    testWidgets('sleeping Kapy lies under a short list, where there is '
        'room, and not over the grid', (tester) async {
      final kapy = find.byKey(const ValueKey('sidebar-sleeping-kapy'));
      await _pump(tester);
      await _open(tester);
      expect(kapy, findsOneWidget);
      expect(
        tester.getRect(kapy).top,
        greaterThanOrEqualTo(tester.getRect(_row(trips)).bottom),
      );
      await _tap(tester, find.byKey(const ValueKey('sidebar-view-grid')));
      expect(kapy, findsNothing);
      await _tap(tester, find.byKey(const ValueKey('sidebar-view-list')));

      // A list that leaves less than 110 pt has no room for him.
      for (var i = 0; i < 9; i++) {
        folders.create('Project $i');
      }
      await tester.pumpAndSettle();
      expect(kapy, findsNothing);
    });

    // M1: his drawing drawn, at each size the goldens use, he shows whole
    // above the foot or not at all, and never makes a short list scroll.
    for (final (name, size) in const [
      ('se', Size(375, 667)),
      ('iphone', Size(393, 852)),
      ('android', Size(412, 915)),
    ]) {
      for (final scale in const [1.0, 1.3, 2.0]) {
        testWidgets('sleeping Kapy shows whole or not at all, $name at text '
            'scale $scale', (tester) async {
          folders.create('Reading');
          prefs.load();
          prefs.setFolderOpen(work.id, true);
          await _pump(tester, size: size, textScale: scale);
          await _open(tester);
          await tester.runAsync(
            () => precacheImage(
              const AssetImage('assets/mascot/kapy_sleeping.webp'),
              tester.element(_panel),
            ),
          );
          await tester.pumpAndSettle();
          final kapy = find.byKey(const ValueKey('sidebar-sleeping-kapy'));
          final list = find.byKey(const ValueKey('sidebar-scroll'));
          final position = tester
              .state<ScrollableState>(
                find.descendant(of: list, matching: find.byType(Scrollable)),
              )
              .position;
          expect(position.maxScrollExtent, 0, reason: 'the list fits');
          if (kapy.evaluate().isEmpty) return;
          final drawn = tester.getRect(kapy);
          final visible = tester.getRect(list);
          final foot = tester.getRect(
            find.byKey(const ValueKey('sidebar-new-notebook')),
          );
          expect(drawn.height, greaterThan(40), reason: 'his drawing is drawn');
          expect(
            drawn.top,
            greaterThanOrEqualTo(tester.getRect(_row(work)).bottom),
          );
          expect(drawn.bottom, lessThanOrEqualTo(visible.bottom));
          expect(drawn.bottom, lessThanOrEqualTo(foot.top));
        });
      }
    }

    testWidgets('with no notebooks yet it says what one is for, and the '
        'switch waits until there are some', (tester) async {
      for (final folder in [clients, work, trips]) {
        folders.delete(folder.id);
      }
      await _pump(tester);
      await _open(tester);
      expect(find.byKey(const ValueKey('sidebar-none')), findsOneWidget);
      expect(find.text('No notebooks yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar-view-switch')), findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-new-notebook')),
        findsOneWidget,
      );
    });

    testWidgets('Find a notebook comes past ten, narrows at any depth with '
        'where each lives, and offers to make the one it can’t find', (
      tester,
    ) async {
      final field = find.byKey(const ValueKey('sidebar-find'));
      for (var i = 0; i < 7; i++) {
        folders.create('Project $i');
      }
      await _pump(tester);
      await _open(tester);
      expect(folders.tree.folders, hasLength(10));
      expect(field, findsNothing, reason: 'ten fit without it');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      folders.create('Reading');
      await tester.pumpAndSettle();
      await _open(tester);
      expect(field, findsOneWidget);
      await tester.enterText(field, 'cli');
      await tester.pumpAndSettle();
      expect(_row(clients), findsOneWidget);
      expect(
        find.descendant(of: _row(clients), matching: find.text('In Work')),
        findsOneWidget,
      );
      expect(_row(trips), findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-place-drawings')),
        findsNothing,
      );

      await tester.enterText(field, 'Zebra');
      await tester.pumpAndSettle();
      final offer = find.byKey(const ValueKey('sidebar-find-new'));
      expect(
        find.descendant(of: offer, matching: find.text('New notebook “Zebra”')),
        findsOneWidget,
      );
      await tester.enterText(field, 'Sample notebook for the year');
      await tester.pumpAndSettle();
      expect(offeredName(tester, offer), (lines: 2, cut: false));
      await tester.enterText(field, 'Sample ' * 9);
      await tester.pumpAndSettle();
      expect(offeredName(tester, offer), (lines: 2, cut: true));
      await tester.enterText(field, 'Zebra');
      await tester.pumpAndSettle();

      await _tap(tester, offer);
      final zebra = folders.tree.top.singleWhere((f) => f.name == 'Zebra');
      expect(_page(zebra), findsOneWidget);
      expect(zebra.look, isNotNull);
    });
  });

  group('New notebook', () {
    final add = find.byKey(const ValueKey('sidebar-new-notebook'));
    final field = find.byKey(const ValueKey('sidebar-name-field'));

    testWidgets('names it in place at the end of the list, and Return saves '
        'it with a cover of its own', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _tap(tester, add);
      expect(field, findsOneWidget);
      expect(
        tester.getRect(field).top,
        greaterThan(tester.getRect(_row(trips)).top),
      );
      await tester.enterText(field, 'Recipes');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final recipes = folders.tree.top.singleWhere((f) => f.name == 'Recipes');
      expect(recipes.look, isNotNull);
      expect(recipes.look!.colour, isNot(trips.look?.colour ?? ''));
      expect(_row(recipes), findsOneWidget);
      expect(_panel, findsOneWidget, reason: 'it stays open');
    });

    testWidgets('an empty name makes nothing', (tester) async {
      await _pump(tester);
      await _open(tester);
      await _tap(tester, add);
      await tester.enterText(field, '   ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folders.tree.folders, hasLength(3));
      expect(field, findsNothing);
    });

    testWidgets('a name already used beside it says so and makes nothing', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester);
      await _tap(tester, add);
      await tester.enterText(field, 'trips');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('There’s already a trips here'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(folders.tree.folders, hasLength(3));
    });
  });
}
