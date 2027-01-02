import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/context_menu.dart' show PopoverAtSpot;
import 'package:kapy_notes/ui/notes_grouping.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:kapy_notes/ui/tag_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/back_forward.dart';
import 'test_fonts.dart';

/// B's calm list (KAP-408): one View menu beside the search, one chip for
/// what narrows the list, the checklist as a pie and media marks on hover.
void main() {
  setUpAll(loadTestFonts);

  void desktop(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    AppPlatform.debugTargetPlatformOverride = platform;
  }

  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Future<void> pumpView(
    WidgetTester tester, {
    NotesShow show = NotesShow.all,
    Set<NoteMedia>? media = const {
      NoteMedia.voice,
      NoteMedia.video,
      NoteMedia.image,
    },
    ValueChanged<NotesShow>? onShowChanged,
    NotesGrouping grouping = NotesGrouping.byDate,
    ValueChanged<NotesGrouping>? onGroupingChanged,
    ValueChanged<NotesWhen>? onWhenChanged,
    Size window = const Size(1200, 800),
    double listWidth = LayoutPrefs.defaultSidebarWidth,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: listWidth,
              child: Align(
                alignment: Alignment.topRight,
                child: NotesListControls(
                  show: show,
                  onShowChanged: onShowChanged ?? (_) {},
                  hiddenListed: true,
                  archivedCount: 12,
                  trashedCount: 0,
                  media: media,
                  onMediaChanged: (_) {},
                  today: DateTime(2026, 11, 26),
                  when: NotesWhen.anyTime,
                  onWhenChanged: onWhenChanged ?? (_) {},
                  grouping: grouping,
                  onGroupingChanged: onGroupingChanged ?? (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  final view = find.byKey(const ValueKey('notes-view'));
  final menu = find.byKey(const ValueKey('notes-filter-menu'));

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('${platform.name}: the View icon is a 28 pt sliders button '
        "named View, and its menu holds Show with When, Media and Group by, "
        'in that order', (tester) async {
      desktop(platform);
      await pumpView(tester);
      expect(tester.getSize(view), const Size(28, 28));
      expect(find.byTooltip('View'), findsOneWidget);
      expect(find.text('All notes'), findsNothing);

      await tester.tap(view);
      await tester.pump();
      expect(menu, findsOneWidget);
      double top(String text) => tester
          .getTopLeft(find.descendant(of: menu, matching: find.text(text)))
          .dy;
      final order = [
        'Show',
        'All notes',
        'Hidden',
        'Archive',
        'When',
        'Media',
        'All media',
        'Voice',
        'Video',
        'Image',
        'Group by',
        'By date',
        'By tag',
        'A–Z',
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          top(order[i]),
          greaterThan(top(order[i - 1])),
          reason: '${order[i]} after ${order[i - 1]}',
        );
      }
      expect(find.text('Layout'), findsNothing);
      expect(find.descendant(of: menu, matching: find.text('12')), findsOne);
      // Right-aligned under the icon, inside the list.
      expect(tester.getRect(menu).right, tester.getRect(view).right);
      expect(tester.getRect(menu).left, greaterThanOrEqualTo(0));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('By tag is a ticked choice that closes the menu', (tester) async {
    desktop(TargetPlatform.macOS);
    NotesGrouping? grouping;
    await pumpView(tester, onGroupingChanged: (value) => grouping = value);
    await tester.tap(view);
    await tester.pump();
    Finder tick(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byWidgetPredicate(
        (widget) => widget is KapyIcon && widget.icon == KapyIcons.checkRounded,
      ),
    );
    expect(tick('notes-grouping-byDate'), findsOneWidget);
    expect(tick('notes-grouping-byTag'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('notes-grouping-byTag')));
    await tester.pump();
    expect(grouping, NotesGrouping.byTag);
    expect(menu, findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("Drawings' View menu has no Media group", (tester) async {
    desktop(TargetPlatform.macOS);
    await pumpView(tester, media: null);
    await tester.tap(view);
    await tester.pump();
    expect(find.text('All drawings'), findsOneWidget);
    expect(find.text('Media'), findsNothing);
    expect(find.text('All media'), findsNothing);
    expect(find.text('Group by'), findsOneWidget);
    expect(find.text('Layout'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the keyboard reaches every row: Tab to the icon, Enter opens '
      'the menu, the arrows walk it, Enter chooses and Escape closes', (
    tester,
  ) async {
    desktop(TargetPlatform.macOS);
    NotesShow? shown;
    NotesGrouping? grouping;
    await pumpView(
      tester,
      onShowChanged: (show) => shown = show,
      onGroupingChanged: (value) => grouping = value,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(menu, findsOneWidget);

    // All notes, then Hidden.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(shown, NotesShow.hidden);
    expect(menu, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(menu, findsOneWidget, reason: 'focus came back to the icon');
    // Up from the top wraps round to the last row, A–Z.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(grouping, NotesGrouping.aToZ);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(menu, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(menu, findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('When opens beside the menu where there is room, and over '
      'part of it in a 400 px window, never in its place', (tester) async {
    desktop(TargetPlatform.macOS);
    NotesWhen? when;
    final whenMenu = find.byKey(const ValueKey('notes-when-menu'));

    await pumpView(tester, onWhenChanged: (value) => when = value);
    await tester.tap(view);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('notes-filter-when')));
    await tester.pump();
    expect(menu, findsOneWidget);
    expect(whenMenu, findsOneWidget);
    expect(
      tester.getRect(whenMenu).left,
      greaterThan(tester.getRect(menu).right),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    await pumpView(
      tester,
      onWhenChanged: (value) => when = value,
      window: const Size(400, 720),
      listWidth: 400,
    );
    await tester.tap(view);
    await tester.pump();
    final whenRow = find.byKey(const ValueKey('notes-filter-when'));
    final rowTop = tester.getRect(whenRow).top;
    await tester.tap(whenRow);
    await tester.pump();
    expect(menu, findsOneWidget, reason: 'the menu stays under it');
    expect(whenMenu, findsOneWidget);
    final placed = tester.getRect(whenMenu);
    final under = tester.getRect(menu);
    expect(placed.right, lessThanOrEqualTo(392));
    expect(placed.left, greaterThanOrEqualTo(8));
    expect(placed.top, rowTop - PopoverAtSpot.besideInset);
    expect(
      math.max(placed.left - under.left, under.right - placed.right),
      greaterThanOrEqualTo(PopoverAtSpot.besidePeek),
      reason: 'some of the menu shows beside it',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(menu, findsOneWidget, reason: 'esc comes back to the menu');
    expect(whenMenu, findsNothing);

    await tester.tap(whenRow);
    await tester.pump();
    await stepOver(tester, whenMenu, BackForwardStep.back, StepBy.button);
    expect(menu, findsOneWidget, reason: "the mouse's Back goes back too");
    expect(whenMenu, findsNothing);
    await stepOver(tester, menu, BackForwardStep.forward, StepBy.button);
    expect(whenMenu, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('notes-filter-when-thisWeek')));
    await tester.pump();
    expect(when, NotesWhen.thisWeek);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('in a 400 px window the keyboard goes into When beside the '
      'menu and back out of it', (tester) async {
    desktop(TargetPlatform.macOS);
    final whenMenu = find.byKey(const ValueKey('notes-when-menu'));
    final whenRow = find.byKey(const ValueKey('notes-filter-when'));
    bool focused(Finder finder) {
      final at = FocusManager.instance.primaryFocus?.context;
      if (at is! Element) return false;
      final target = tester.element(finder);
      var inside = identical(at, target);
      at.visitAncestorElements((element) {
        inside = inside || identical(element, target);
        return !inside;
      });
      return inside;
    }

    await pumpView(tester, window: const Size(400, 720), listWidth: 400);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 20 && !focused(whenRow); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(whenMenu, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(
      focused(
        find.byKey(
          ValueKey('notes-filter-when-${NotesWhen.values.first.name}'),
        ),
      ),
      isTrue,
      reason: 'the submenu starts at its first row',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(whenMenu, findsNothing);
    expect(menu, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focused(menu), isTrue, reason: 'the keyboard is back in the menu');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(menu, findsNothing);
    expect(focused(view), isTrue, reason: 'focus goes back to the View icon');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('in a short window the menu scrolls, and its last row is still '
      'reached', (tester) async {
    desktop(TargetPlatform.macOS);
    NotesGrouping? grouping;
    await pumpView(
      tester,
      window: const Size(1200, 360),
      onGroupingChanged: (value) => grouping = value,
    );
    await tester.tap(view);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    final bottom = tester.getRect(menu).bottom;
    expect(
      bottom,
      lessThanOrEqualTo(360 - 12),
      reason: 'the menu ends inside the window',
    );
    final cut = [
      for (final element
          in find
              .descendant(of: menu, matching: find.byType(GestureDetector))
              .evaluate())
        tester.getRect(find.byWidget(element.widget)),
    ].where((row) => row.top < bottom - 6 && row.bottom > bottom - 6);
    expect(cut, isNotEmpty, reason: 'half a row shows at the foot');
    final row = cut.first;
    expect(
      (bottom - 6 - row.top) / row.height,
      closeTo(0.5, 0.1),
      reason: 'the menu ends halfway down a row',
    );
    final last = find.byKey(const ValueKey('notes-grouping-aToZ'));
    await tester.ensureVisible(last);
    await tester.pump();
    await tester.tap(last);
    expect(grouping, NotesGrouping.aToZ);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('in a short window a row the keyboard reaches by wrapping '
      'round is scrolled into sight', (tester) async {
    desktop(TargetPlatform.macOS);
    await pumpView(tester, window: const Size(1200, 360));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    final box = tester.getRect(menu);
    bool inSight(String key) {
      final row = tester.getRect(find.byKey(ValueKey(key)));
      return row.top >= box.top && row.bottom <= box.bottom;
    }

    // Up from the top wraps round to A–Z, at the foot.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(inSight('notes-grouping-aToZ'), isTrue);

    // Down from A–Z wraps round to All notes, at the top.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(inSight('notes-filter-all'), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("an iPad's View icon opens the touch popover, which adds "
      'Group by', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    NotesGrouping? grouping;
    await pumpView(tester, onGroupingChanged: (value) => grouping = value);
    await tester.tap(view);
    await tester.pumpAndSettle();
    expect(find.text('Group by'), findsOneWidget);
    expect(find.text('Layout'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('notes-grouping-aToZ')));
    await tester.pumpAndSettle();
    expect(grouping, NotesGrouping.aToZ);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('in landscape the touch menu scrolls and Drawings omits Media', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    NotesShow? chosen;
    await pumpView(
      tester,
      window: const Size(844, 360),
      media: null,
      onShowChanged: (show) => chosen = show,
    );
    await tester.tap(view);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('notes-filter-popover'));
    expect(tester.getRect(menu).bottom, lessThanOrEqualTo(348));
    expect(find.text('All drawings'), findsOneWidget);
    expect(find.text('Media'), findsNothing);
    final last = find.byKey(const ValueKey('notes-grouping-aToZ'));
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    expect(find.text('Done').hitTestable(), findsOneWidget);
    final trash = find.byKey(const ValueKey('notes-filter-trash'));
    await tester.ensureVisible(trash);
    await tester.pumpAndSettle();
    await tester.tap(trash);
    await tester.pumpAndSettle();
    expect(chosen, NotesShow.trash);
    expect(menu, findsNothing);
  });

  testWidgets("a phone's filter row has no Group by", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: NotesListControls(
            show: NotesShow.all,
            onShowChanged: (_) {},
            hiddenListed: true,
            archivedCount: 0,
            trashedCount: 0,
            media: NoteMedia.values.toSet(),
            onMediaChanged: (_) {},
            today: DateTime(2026, 11, 26),
            grouping: NotesGrouping.byDate,
            onGroupingChanged: (_) {},
            phone: true,
          ),
        ),
      ),
    );
    expect(view, findsNothing);
    await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
    await tester.pumpAndSettle();
    expect(find.text('Media'), findsOneWidget);
    expect(find.text('Group by'), findsNothing);
    expect(find.text('Layout'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  group('the chip', () {
    final chip = find.byKey(const ValueKey('notes-filter-chip'));

    Future<void> pumpChip(
      WidgetTester tester, {
      double width = 300,
      VoidCallback? onClear,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Align(
                alignment: Alignment.centerLeft,
                child: NotesFilterChip(
                  show: NotesShow.hidden,
                  media: const {NoteMedia.voice, NoteMedia.image},
                  tags: null,
                  when: NotesWhen.thisWeek,
                  onClear: onClear ?? () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    test('shows only while something narrows the list', () {
      final every = NoteMedia.values.toSet();
      expect(
        NotesFilterChip.shows(
          show: NotesShow.all,
          media: every,
          tags: null,
          when: NotesWhen.anyTime,
        ),
        isFalse,
      );
      for (final (show, media, span) in [
        (NotesShow.archive, every, NotesWhen.anyTime),
        (NotesShow.all, {NoteMedia.voice}, NotesWhen.anyTime),
        (NotesShow.all, every, NotesWhen.today),
      ]) {
        expect(
          NotesFilterChip.shows(
            show: show,
            media: media,
            tags: null,
            when: span,
          ),
          isTrue,
        );
      }
    });

    testWidgets('names every filter in menu order, with the whole in its '
        'tooltip and a ✕', (tester) async {
      desktop(TargetPlatform.macOS);
      final semantics = tester.ensureSemantics();
      await pumpChip(tester);
      const label = 'Hidden · Voice, Image · This week';
      expect(find.text(label), findsOneWidget);
      expect(find.byTooltip(label), findsOneWidget);
      expect(
        find.descendant(
          of: chip,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is KapyIcon && widget.icon == KapyIcons.closeRounded,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('$label, back to All notes'),
        findsOneWidget,
      );
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets("in Drawings it names No tag and goes back to All drawings", (
      tester,
    ) async {
      desktop(TargetPlatform.macOS);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: NotesFilterChip(
                show: NotesShow.all,
                media: null,
                tags: const TagFilter(none: true),
                when: NotesWhen.anyTime,
                onClear: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('No tag'), findsOneWidget);
      expect(
        find.bySemanticsLabel('No tag, back to All drawings'),
        findsOneWidget,
      );
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('runs out of room in "…" before its ✕', (tester) async {
      desktop(TargetPlatform.macOS);
      await pumpChip(tester, width: 120);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(chip).width, lessThanOrEqualTo(120));
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(of: chip, matching: find.byType(RichText)),
      );
      expect(words.didExceedMaxLines, isTrue);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a click or Enter goes back to everything', (tester) async {
      desktop(TargetPlatform.macOS);
      var cleared = 0;
      await pumpChip(tester, onClear: () => cleared++);
      await tester.tap(chip);
      expect(cleared, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(cleared, 2);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('a row', () {
    Note withPicture(String body) => Note(
      id: 'note-1',
      body: '$body\n${NoteAttachmentRef.placeholder}',
      createdAt: DateTime(2026, 11, 1),
      updatedAt: DateTime(2026, 11, 17, 11, 15),
      attachments: [
        NoteImageRef(
          offset: body.length + 1,
          hash: 'pic',
          key: Uint8List(32),
          mime: 'image/png',
          width: 4,
          height: 3,
          bytes: 12,
        ),
      ],
    );

    Future<void> pumpRow(
      WidgetTester tester,
      Note note, {
      bool hovering = false,
      bool selected = false,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: TagMarks(
            marksOf: (_) => const [],
            child: Center(
              child: SizedBox(
                width: 320,
                child: NoteListRowFace(
                  note: note,
                  glance: NoteGlance.of(note, null),
                  date: '11:15',
                  selected: selected,
                  hovering: hovering,
                  previews: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final picture = find.byWidgetPredicate(
      (widget) => widget is KapyIcon && widget.icon == NoteMedia.image.icon,
    );

    testWidgets('shows what the note holds just before its time, at rest, '
        'hovered and open (E3)', (tester) async {
      desktop(TargetPlatform.macOS);
      final note = withPicture('Moodboard\nWarm light, linen');
      for (final (hovering, selected) in [
        (false, false),
        (true, false),
        (false, true),
      ]) {
        await pumpRow(tester, note, hovering: hovering, selected: selected);
        expect(picture, findsOneWidget);
        expect(find.text('Warm light, linen'), findsOneWidget);
        final mark = tester.getRect(picture);
        final time = tester.getRect(find.text('11:15'));
        expect(mark.right, lessThanOrEqualTo(time.left));
        expect(mark.center.dy, closeTo(time.center.dy, 2));
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('keeps the lock in sight at rest', (tester) async {
      desktop(TargetPlatform.macOS);
      final note = withPicture('Moodboard\nWarm light, linen');
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: TagMarks(
              marksOf: (_) => const [],
              child: SizedBox(
                width: 320,
                child: NoteListRowFace(
                  note: note,
                  glance: NoteGlance.of(note, null),
                  date: '11:15',
                  selected: false,
                  hovering: false,
                  locked: true,
                  previews: true,
                ),
              ),
            ),
          ),
        ),
      );
      final lock = find.byWidgetPredicate(
        (widget) => widget is KapyIcon && widget.icon == KapyIcons.lockRounded,
      );
      expect(lock, findsOneWidget);
      final title = tester.getRect(find.text('Moodboard'));
      final lockRect = tester.getRect(lock);
      expect(
        lockRect.center.dy,
        moreOrLessEquals(title.center.dy, epsilon: 1),
        reason: 'it sits on the title line',
      );
      expect(
        lockRect.right,
        lessThanOrEqualTo(tester.getRect(find.text('11:15')).left),
        reason: 'before the time',
      );
      expect(
        tester.getRect(find.text('Warm light, linen')).left,
        title.left,
        reason: 'so the preview starts on the title edge',
      );
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
