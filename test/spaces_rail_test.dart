import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/sync_service.dart';
import 'package:kapy_notes/ui/app_logo.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/window_drag_area.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'spaces-rail-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

Widget harness(SpacesRail rail) => MaterialApp(
  theme: KapyTheme.dark(),
  home: Material(
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(height: 760, child: rail),
    ),
  ),
);

SpacesRail rail({
  LibrarySpace space = LibrarySpace.notes,
  ValueChanged<LibrarySpace>? onSelected,
  int? invitations,
  bool tasks = false,
  WritingStreak? streak,
  VoidCallback? onAccountPressed,
  AccountUser? user,
  SyncStatus? syncStatus,
  Map<LibrarySpace, ShortcutBinding> spaceShortcuts = const {},
}) => SpacesRail(
  space: space,
  onSelected: onSelected ?? (_) {},
  onSettingsPressed: () {},
  invitations: invitations,
  tasks: tasks,
  streak: streak,
  onAccountPressed: onAccountPressed,
  user: user,
  syncStatus: syncStatus,
  spaceShortcuts: spaceShortcuts,
);

/// The rail's semantics for the space called [name].
Object space(WidgetTester tester, String name) =>
    tester.getSemantics(find.byKey(ValueKey('rail-$name')));

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  testWidgets('Tasks sits after Notes once there is a task index, with no '
      'count on it, as D01 draws it', (tester) async {
    await tester.pumpWidget(harness(rail()));
    expect(find.byKey(const ValueKey('rail-tasks')), findsNothing);

    LibrarySpace? asked;
    await tester.pumpWidget(
      harness(rail(tasks: true, onSelected: (open) => asked = open)),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('rail-tasks'))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('rail-notes'))).dy,
      ),
    );
    expect(find.byKey(const ValueKey('rail-tasks-badge')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('rail-tasks')),
        matching: find.byWidgetPredicate(
          (widget) => widget is Text && int.tryParse(widget.data ?? '') != null,
        ),
      ),
      findsNothing,
    );
    expect(space(tester, 'tasks'), isSemantics(label: 'Tasks'));
    await tester.tap(find.byKey(const ValueKey('rail-tasks')));
    expect(asked, LibrarySpace.tasks);
  });

  testWidgets('a space asks to be opened, and the open one is marked', (
    tester,
  ) async {
    LibrarySpace? asked;
    await tester.pumpWidget(
      harness(
        rail(space: LibrarySpace.drawings, onSelected: (open) => asked = open),
      ),
    );

    expect(space(tester, 'drawings'), isSemantics(isSelected: true));
    expect(space(tester, 'notes'), isSemantics(isSelected: false));

    await tester.tap(find.byKey(const ValueKey('rail-notes')));
    expect(asked, LibrarySpace.notes);
  });

  testWidgets('Shared waits for an account, then counts its invitations', (
    tester,
  ) async {
    await tester.pumpWidget(harness(rail()));
    expect(find.byKey(const ValueKey('rail-shared')), findsNothing);

    await tester.pumpWidget(harness(rail(invitations: 0)));
    expect(find.byKey(const ValueKey('rail-shared')), findsOneWidget);
    expect(find.byKey(const ValueKey('rail-shared-badge')), findsNothing);
    expect(find.bySemanticsLabel('Shared with me'), findsOneWidget);

    await tester.pumpWidget(harness(rail(invitations: 2)));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('rail-shared-badge')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    final badge = find.descendant(
      of: find.byKey(const ValueKey('rail-shared-badge')),
      matching: find.byType(Container),
    );
    expect(
      (tester.widget<Container>(badge).decoration! as BoxDecoration).color,
      waitingMarker,
    );
    expect(
      find.bySemanticsLabel('Shared with me, 2 invitations'),
      findsOneWidget,
    );
  });

  testWidgets('icons rest in T2, stay T2 under the pointer, take the tonal '
      'ink when open, and are named by a tooltip rather than a caption', (
    tester,
  ) async {
    final palette = KapyTheme.darkPalette;
    await tester.pumpWidget(harness(rail()));
    final drawings = find.byKey(const ValueKey('rail-drawings'));
    Color? icon(Finder item, KapyIconData data) => tester
        .widget<KapyIcon>(
          find.descendant(of: item, matching: findKapyIcon(data)),
        )
        .color;
    String tooltip(Finder item) => tester
        .widget<Tooltip>(
          find.descendant(of: item, matching: find.byType(Tooltip)),
        )
        .message!;

    expect(icon(drawings, KapyIcons.drawingsOutlined), palette.textSecondary);
    expect(
      find.descendant(of: drawings, matching: find.byType(Text)),
      findsNothing,
    );
    expect(tooltip(drawings), 'Drawings');
    expect(
      icon(find.byKey(const ValueKey('rail-notes')), KapyIcons.noteOutlined),
      palette.textPrimary,
    );
    expect(
      icon(
        find.byKey(const ValueKey('rail-settings')),
        KapyIcons.settingsGearOutlined,
      ),
      palette.textSecondary,
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(drawings));
    await tester.pumpAndSettle();
    expect(icon(drawings, KapyIcons.drawingsOutlined), palette.textSecondary);
  });

  testWidgets("Shared's count sits on its square's top corner and grows "
      'inward, staying inside the rail at 99+', (tester) async {
    for (final (count, words, width) in [(2, '2', 20.0), (120, '99+', null)]) {
      await tester.pumpWidget(harness(rail(invitations: count)));
      final tile = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('rail-shared')),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final badge = find.byKey(const ValueKey('rail-shared-badge'));
      final pill = tester.getRect(badge);
      final edge = tester.getRect(find.byType(SpacesRail));
      // 16 tall inside its 2 px ring, 4 over the square's top and 2 in from
      // the rail's edge. It keeps to the icon's top right: its left third
      // and its lower half stay clear.
      final icon = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('rail-shared')),
          matching: find.byType(KapyIcon),
        ),
      );
      expect(pill.height, 20, reason: words);
      expect(pill.top - tile.top, moreOrLessEquals(-4), reason: words);
      expect(edge.right - pill.right, moreOrLessEquals(2), reason: words);
      expect(
        pill.left,
        greaterThanOrEqualTo(icon.left + icon.width / 3),
        reason: words,
      );
      expect(pill.bottom, lessThanOrEqualTo(icon.center.dy), reason: words);
      if (width != null) expect(pill.width, width, reason: words);
      expect(
        find.descendant(of: badge, matching: find.text(words)),
        findsOneWidget,
      );
    }
    expect(
      tester
          .widget<Tooltip>(
            find.descendant(
              of: find.byKey(const ValueKey('rail-shared')),
              matching: find.byType(Tooltip),
            ),
          )
          .message,
      'Shared · 120 invitations waiting',
    );

    await tester.pumpWidget(harness(rail(invitations: 0)));
    expect(find.byKey(const ValueKey('rail-shared-badge')), findsNothing);
  });

  testWidgets('each tooltip names its keys after the name, and after what '
      'waits under Shared', (tester) async {
    final notes = ShortcutPrefs.defaultFor(ShortcutAction.showNotes)!;
    final shared = ShortcutPrefs.defaultFor(ShortcutAction.showShared)!;
    await tester.pumpWidget(
      harness(
        rail(
          invitations: 1,
          spaceShortcuts: {
            LibrarySpace.notes: notes,
            LibrarySpace.shared: shared,
          },
        ),
      ),
    );
    String tooltip(String name) => tester
        .widget<Tooltip>(
          find.descendant(
            of: find.byKey(ValueKey('rail-$name')),
            matching: find.byType(Tooltip),
          ),
        )
        .message!;
    expect(notes.keycapLabel, isNotEmpty);
    expect(tooltip('notes'), 'Notes  ${notes.keycapLabel}');
    expect(tooltip('drawings'), 'Drawings');
    expect(
      tooltip('shared'),
      'Shared · 1 invitation waiting  ${shared.keycapLabel}',
    );
    expect(
      find.bySemanticsLabel('Shared with me, 1 invitation'),
      findsOneWidget,
    );
  });

  testWidgets('a square fills in desk.selected while open and desk.hover '
      'under the pointer, and is bare otherwise', (tester) async {
    final palette = KapyTheme.darkPalette;
    await tester.pumpWidget(harness(rail()));
    Color? fill(String name) =>
        (tester
                    .widget<AnimatedContainer>(
                      find.descendant(
                        of: find.byKey(ValueKey('rail-$name')),
                        matching: find.byType(AnimatedContainer),
                      ),
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    expect(fill('notes'), palette.desk.selected);
    expect(fill('drawings'), isNull);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(
      location: tester.getCenter(find.byKey(const ValueKey('rail-drawings'))),
    );
    await tester.pumpAndSettle();
    expect(fill('drawings'), palette.desk.hover);
    expect(fill('notes'), palette.desk.selected);

    await mouse.moveTo(const Offset(400, 700));
    await tester.pumpAndSettle();
    expect(fill('drawings'), isNull);
  });

  testWidgets('the Kapy mark heads the rail with its pale edge on a dark '
      'rail, 24 across, and drags the window', (tester) async {
    await tester.pumpWidget(harness(rail()));
    final markArea = find.byKey(const ValueKey('rail-mark'));
    final mark = find.descendant(of: markArea, matching: find.byType(KapyMark));
    expect(mark, findsOneWidget);
    expect(tester.widget<KapyMark>(mark).mark, BrandMark.onBlack);
    expect(tester.getSize(mark).width, 24);
    expect(
      find.ancestor(of: markArea, matching: find.byType(WindowDragArea)),
      findsWidgets,
    );
    expect(
      tester.getRect(mark).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const ValueKey('rail-notes'))).top,
      ),
    );
    expect(
      tester.getCenter(mark).dx,
      moreOrLessEquals(tester.getCenter(find.byType(SpacesRail)).dx),
    );
  });

  testWidgets('Hidden and the archive are filter choices, not places', (
    tester,
  ) async {
    await tester.pumpWidget(harness(rail(tasks: true, invitations: 0)));
    expect(find.byKey(const ValueKey('rail-hidden')), findsNothing);
    expect(find.byKey(const ValueKey('rail-archive')), findsNothing);
  });

  for (final (name, theme) in [
    ('dark', KapyTheme.dark()),
    ('light', KapyTheme.light()),
  ]) {
    for (final wroteToday in [true, false]) {
      testWidgets('the streak flame is the $name theme\'s red '
          '${wroteToday ? 'once today is written' : 'while it waits'}', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  height: 760,
                  child: rail(
                    streak: WritingStreak(days: 9, wroteToday: wroteToday),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final flame = find.descendant(
          of: find.byKey(const ValueKey('rail-streak')),
          matching: findKapyIcon(KapyIcons.fireOutlined),
        );
        expect(tester.widget<KapyIcon>(flame).color, theme.colorScheme.error);
        expect(find.text('9 days'), findsOneWidget);
      });
    }
  }

  // At double-size text and past it, the streak's words keep inside the
  // rail rather than spilling past its edges (rc-log734 add.12).
  for (final scale in const [2.0, 3.1]) {
    for (final days in const [1, 12, 365]) {
      for (final touch in [false, true]) {
        final which = touch ? "a tablet's rail" : 'the rail';
        testWidgets('at ${scale}x text, $days-day streak words stay inside '
            '$which', (tester) async {
          if (touch) {
            AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
          }
          final streak = WritingStreak(days: days, wroteToday: true);
          final Widget bar = touch
              ? TouchRail(
                  space: TouchSpace.notes,
                  onSelected: (_) {},
                  onCreate: () {},
                  onSettings: () {},
                  streak: streak,
                )
              : rail(streak: streak);
          await tester.pumpWidget(
            MaterialApp(
              theme: KapyTheme.dark(),
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Material(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(height: 900, child: bar),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final edges = tester.getRect(find.byWidget(bar));
          final words = find.descendant(
            of: find.byKey(
              ValueKey(touch ? 'touch-rail-streak' : 'rail-streak'),
            ),
            matching: find.text(days == 1 ? '1 day' : '$days days'),
          );
          expect(words, findsOneWidget);
          final drawn = tester.getRect(words);
          const inset = StreakMark.railInset;
          expect(drawn.left, greaterThanOrEqualTo(edges.left + inset - 1e-6));
          expect(drawn.right, lessThanOrEqualTo(edges.right - inset + 1e-6));
          expect(
            drawn.height,
            greaterThan(14),
            reason: 'the words still grow with the text, as far as fits',
          );
          final paragraph = tester.renderObject<RenderParagraph>(words);
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicWidth(double.infinity) - 1e-6,
            ),
            reason: 'the words are shown whole, not cut off at the edge',
          );
        });
      }
    }
  }

  // A touch rail's tiles grow taller with the text rather than spill their
  // names, which all shrink together to where the longest fits inside the
  // rail's width (KAP-1008).
  for (final scale in const [1.0, 2.0, 3.1]) {
    testWidgets('at ${scale}x text, every place on a touch rail keeps its '
        'name whole inside its tile, every name the same size', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      final bar = TouchRail(
        space: TouchSpace.folders,
        onSelected: (_) {},
        onCreate: () {},
        onSettings: () {},
        tasks: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(height: 1200, child: bar),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final edges = tester.getRect(find.byWidget(bar));
      const places = {
        TouchSpace.notes: 'Notes',
        TouchSpace.folders: 'Notebooks',
        TouchSpace.kapyAi: 'Kapy AI',
        TouchSpace.tasks: 'Tasks',
        TouchSpace.calendar: 'Calendar',
      };
      final sizes = <double>{};
      for (final MapEntry(key: space, value: name) in places.entries) {
        final tile = find.byKey(ValueKey('touch-rail-${space.name}'));
        expect(tile, findsOneWidget, reason: name);
        final words = find.descendant(of: tile, matching: find.text(name));
        expect(words, findsOneWidget, reason: name);
        final tileRect = tester.getRect(tile);
        final drawn = tester.getRect(words);
        expect(tileRect.height, greaterThanOrEqualTo(60), reason: name);
        expect(drawn.left, greaterThanOrEqualTo(edges.left), reason: name);
        expect(drawn.right, lessThanOrEqualTo(edges.right), reason: name);
        expect(drawn.top, greaterThanOrEqualTo(tileRect.top), reason: name);
        expect(
          drawn.bottom,
          lessThanOrEqualTo(tileRect.bottom + 1e-6),
          reason: name,
        );
        final paragraph = tester.renderObject<RenderParagraph>(words);
        expect(
          paragraph.size.width,
          greaterThanOrEqualTo(
            paragraph.getMaxIntrinsicWidth(double.infinity) - 1e-6,
          ),
          reason: '$name is shown whole, not cut off',
        );
        expect(
          drawn.width,
          moreOrLessEquals(paragraph.size.width, epsilon: 0.5),
          reason: '$name is set at its size, not shrunk again to fit',
        );
        sizes.add(
          (paragraph.textScaler.scale(100) * 1000).roundToDouble() / 1000,
        );
      }
      expect(sizes, hasLength(1), reason: 'one size for every name');
      if (scale == 1) expect(sizes.single, 100);
    });
  }

  testWidgets('a run of days shows as a flame, and no run shows nothing', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(rail(streak: const WritingStreak(days: 0, wroteToday: false))),
    );
    expect(find.byKey(const ValueKey('rail-streak')), findsNothing);

    await tester.pumpWidget(
      harness(rail(streak: const WritingStreak(days: 3, wroteToday: false))),
    );
    await tester.pumpAndSettle();
    expect(find.text('3 days'), findsOneWidget);
    expect(
      find.byTooltip('Write today to keep your 3-day streak'),
      findsOneWidget,
    );
  });

  // KAP-859: a click on the flame opens a small card: the streak in words and
  // the last 7 days, those written on filled and today ringed till it is.
  testWidgets('clicking the flame opens a card with the streak in words and '
      'the last 7 days', (tester) async {
    const week = [false, true, false, true, true, true, true];
    await tester.pumpWidget(
      harness(
        rail(
          streak: const WritingStreak(days: 4, wroteToday: true, week: week),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final mark = find.byKey(const ValueKey('rail-streak'));
    final card = find.byKey(const ValueKey('streak-card'));
    expect(card, findsNothing);

    await tester.tap(mark);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.text('4 days in a row'), findsOneWidget);
    expect(find.text('You wrote today.'), findsOneWidget);
    final flame = Theme.of(tester.element(card)).colorScheme.error;
    for (var index = 0; index < 7; index++) {
      final square = tester.widget<Container>(
        find.descendant(
          of: find.byKey(ValueKey('streak-day-$index')),
          matching: find.byType(Container),
        ),
      );
      final fill = (square.decoration! as BoxDecoration).color;
      expect(fill == flame, week[index], reason: 'day $index');
    }
    expect(
      tester.getRect(card).left,
      greaterThan(tester.getRect(mark).right),
      reason: 'beside the rail, not over it',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
  });

  testWidgets('the card says a streak waiting on today, and rings today', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: Center(
            child: StreakCard(
              streak: WritingStreak(
                days: 1,
                wroteToday: false,
                week: const [false, false, false, false, false, true, false],
                today: WritingStreak.dayOf(DateTime(2026, 12, 11)),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('1 day so far'), findsOneWidget);
    expect(
      find.text('Write something today to keep it going.'),
      findsOneWidget,
    );
    expect(
      [
        for (var index = 0; index < 7; index++)
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(ValueKey('streak-day-$index')),
                  matching: find.byType(Text),
                ),
              )
              .data,
      ],
      ['S', 'S', 'M', 'T', 'W', 'T', 'F'],
      reason: 'the 7 days up to Friday 11 Dec',
    );
    final today = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('streak-day-6')),
        matching: find.byType(Container),
      ),
    );
    expect((today.decoration! as BoxDecoration).border, isNotNull);
    expect(
      find.bySemanticsLabel('Written on Thu of the last 7 days'),
      findsOneWidget,
    );
  });

  // KAP-864: the card names its days from the clock the notes store counted
  // the streak on, not the system's, so across midnight its letters and its
  // filled days stay on the same day.
  testWidgets('a card opened across midnight names the days it fills', (
    tester,
  ) async {
    var now = DateTime(2026, 12, 10, 21);
    final notes = NotesStore(_MemoryStore(), now: () => now);
    await notes.load();
    final note = notes.create();
    notes.updateBody(note.id, 'Thursday');
    now = DateTime(2026, 12, 11, 23, 59, 30);
    notes.updateBody(note.id, 'Thursday\nFriday');
    final beforeMidnight = notes.streak;
    now = DateTime(2026, 12, 12, 0, 0, 30);
    final afterMidnight = notes.streak;

    Future<void> open(WritingStreak streak) => tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: Center(child: StreakCard(streak: streak)),
        ),
      ),
    );
    List<String?> letters() => [
      for (var index = 0; index < 7; index++)
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(ValueKey('streak-day-$index')),
                matching: find.byType(Text),
              ),
            )
            .data,
    ];
    List<bool> filled() {
      final flame = Theme.of(
        tester.element(find.byKey(const ValueKey('streak-card'))),
      ).colorScheme.error;
      return [
        for (var index = 0; index < 7; index++)
          (tester
                          .widget<Container>(
                            find.descendant(
                              of: find.byKey(ValueKey('streak-day-$index')),
                              matching: find.byType(Container),
                            ),
                          )
                          .decoration!
                      as BoxDecoration)
                  .color ==
              flame,
      ];
    }

    await open(beforeMidnight);
    expect(letters(), ['S', 'S', 'M', 'T', 'W', 'T', 'F']);
    expect(filled(), [false, false, false, false, false, true, true]);
    expect(find.text('You wrote today.'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Written on Thu, Fri of the last 7 days'),
      findsOneWidget,
    );

    await open(afterMidnight);
    expect(letters(), ['S', 'M', 'T', 'W', 'T', 'F', 'S']);
    expect(filled(), [false, false, false, false, true, true, false]);
    expect(
      find.text('Write something today to keep it going.'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Written on Thu, Fri of the last 7 days'),
      findsOneWidget,
    );
  });

  group('the account', () {
    const user = AccountUser(
      id: 'user-1',
      email: 'sanjay@example.com',
      emailVerified: true,
      name: 'Sanjay',
    );

    Color? dot(WidgetTester tester) {
      final found = find.descendant(
        of: find.byKey(const ValueKey('rail-sync-dot')),
        matching: find.byType(Container),
      );
      if (found.evaluate().isEmpty) return null;
      return (tester.widget<Container>(found).decoration! as BoxDecoration)
          .color;
    }

    testWidgets('is left off a build with no account to show', (tester) async {
      await tester.pumpWidget(harness(rail()));
      expect(find.byKey(const ValueKey('rail-account')), findsNothing);
    });

    testWidgets('shows who is signed in, and opens Account & sync', (
      tester,
    ) async {
      var opened = 0;
      await tester.pumpWidget(
        harness(
          rail(
            onAccountPressed: () => opened++,
            user: user,
            syncStatus: SyncStatus.idle,
          ),
        ),
      );

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('rail-account')),
          matching: find.text('S'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Sanjay\nSynced'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rail-account')));
      expect(opened, 1);
    });

    testWidgets('is a control fill circle with no line, in dark and light', (
      tester,
    ) async {
      BoxDecoration face() =>
          tester
                  .widget<Container>(
                    find
                        .ancestor(
                          of: find.text('S'),
                          matching: find.byType(Container),
                        )
                        .first,
                  )
                  .decoration!
              as BoxDecoration;

      await tester.pumpWidget(
        harness(rail(onAccountPressed: () {}, user: user)),
      );
      expect(face().color, KapyTheme.darkPalette.controlBackground);
      expect(face().border, isNull);

      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Material(
            child: SizedBox(
              height: 760,
              child: rail(onAccountPressed: () {}, user: user),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(face().color, KapyTheme.lightPalette.controlBackground);
      expect(face().border, isNull);
    });

    testWidgets('carries no dot while sync is fine, and a dot for every '
        'problem', (tester) async {
      Future<void> pumpWith(SyncStatus? status) => tester.pumpWidget(
        harness(rail(onAccountPressed: () {}, user: user, syncStatus: status)),
      );
      const fine = [SyncStatus.idle, SyncStatus.syncing];
      const waiting = [
        SyncStatus.offline,
        SyncStatus.unreachable,
        SyncStatus.keysChanged,
      ];
      const problems = [
        SyncStatus.signedOut,
        SyncStatus.locked,
        SyncStatus.outdated,
        SyncStatus.failed,
      ];
      expect([
        ...fine,
        ...waiting,
        ...problems,
      ], unorderedEquals(SyncStatus.values));

      await pumpWith(null);
      expect(dot(tester), isNull);
      for (final status in fine) {
        await pumpWith(status);
        expect(dot(tester), isNull, reason: status.name);
      }
      for (final status in waiting) {
        await pumpWith(status);
        expect(
          dot(tester),
          KapyTheme.darkPalette.textTertiary,
          reason: status.name,
        );
      }
      final error = Theme.of(
        tester.element(find.byKey(const ValueKey('rail-account'))),
      ).colorScheme.error;
      for (final status in problems) {
        await pumpWith(status);
        expect(dot(tester), error, reason: status.name);
      }
    });

    testWidgets("is the board's 24 circle with a 10 letter, 16 from the "
        'bottom, under the gear and the streak at its spacing', (tester) async {
      await tester.pumpWidget(
        harness(
          rail(
            streak: const WritingStreak(days: 1, wroteToday: true),
            onAccountPressed: () {},
            user: user,
            syncStatus: SyncStatus.idle,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final account = tester.getRect(
        find.byKey(const ValueKey('account-circle')),
      );
      expect(account.size, const Size.square(24));
      final letter = tester.widget<Text>(find.text('S')).style!;
      expect(letter.fontSize, 10);
      expect(letter.height, 12 / 10);
      expect(letter.letterSpacing, 0);

      final streak = find.byKey(const ValueKey('rail-streak'));
      final settings = tester.getRect(
        find.byKey(const ValueKey('rail-settings')),
      );
      // 16 from the window's foot: 6 round the circle in its 36 square, 2
      // in the rail, and the inset pane's 8 under it.
      expect(
        tester.getRect(find.byType(SpacesRail)).bottom -
            account.bottom +
            WindowPane.inset,
        16,
      );
      expect(settings.size, const Size.square(36));
      expect(account.top - settings.bottom, 10);
      expect(settings.top - tester.getRect(streak).bottom, 8);
      expect(
        tester.getTopLeft(find.text('1 day')).dy -
            tester
                .getRect(
                  find.descendant(
                    of: streak,
                    matching: findKapyIcon(KapyIcons.fireOutlined),
                  ),
                )
                .bottom,
        3,
      );
    });
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('fits the smallest ${platform.name} window with every space', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      // A Windows minimum is the outer window, and its caption and frame take
      // some forty points of that. macOS draws its title bar over the rail.
      final height =
          LayoutPrefs.minimumWindowSize.height -
          (platform == TargetPlatform.windows ? 40 : 0);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                height: height,
                child: rail(
                  invitations: 2,
                  tasks: true,
                  streak: const WritingStreak(days: 3, wroteToday: true),
                  onAccountPressed: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byKey(const ValueKey('rail-account'))).bottom,
        lessThanOrEqualTo(height),
      );
    });
  }

  testWidgets(
    "the account letter is round(0.43 x the circle), regular, untracked (D7)",
    (tester) async {
      for (final (extent, size) in [
        (AccountAvatar.railExtent, 10.0),
        (AccountAvatar.phoneExtent, 14.0),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Center(
                child: AccountAvatar(
                  onPressed: () {},
                  extent: extent,
                  user: const AccountUser(
                    id: 'u1',
                    email: 'sam@example.com',
                    emailVerified: true,
                    name: 'Sam Rivera',
                  ),
                ),
              ),
            ),
          ),
        );
        final style = tester.widget<Text>(find.text('S')).style!;
        expect(style.fontSize, size, reason: 'at $extent');
        expect(style.letterSpacing, 0);
        expect(style.fontWeight, AppWeight.font(AppWeight.regular));
      }
    },
  );
}
