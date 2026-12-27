import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/ui/notes_list.dart' show CountBadge;
import 'package:kapy_notes/ui/phone_home_header.dart';
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  const user = AccountUser(
    id: 'user-1',
    email: 'sanjay@example.com',
    emailVerified: true,
    name: 'Sanjay',
  );
  final notesTitle = find.byKey(const ValueKey('home-title-notes'));
  final tasksTitle = find.byKey(const ValueKey('home-title-tasks'));
  final menu = find.byKey(const ValueKey('sidebar-menu'));
  final menuDot = find.byKey(const ValueKey('sidebar-menu-dot'));
  final notesCount = find.byKey(const ValueKey('phone-title-count-Notes'));
  final streakMark = find.byKey(const ValueKey('phone-streak'));
  final avatar = find.byKey(const ValueKey('phone-account'));
  final circle = find.descendant(
    of: avatar,
    matching: find.byKey(const ValueKey('account-circle')),
  );
  CalcPalette palette() => KapyTheme.dark().extension<CalcPalette>()!;

  Future<List<String>> pumpHeader(
    WidgetTester tester, {
    PhoneHeading heading = PhoneHeading.notes,
    int notesCount = 37,
    int tasksCount = 6,
    bool withMenu = true,
    bool dot = false,
    WritingStreak? streak = const WritingStreak(days: 1, wroteToday: true),
    AccountUser? signedIn = user,
    double width = 393,
    double scale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: PhoneHomeHeader(
              heading: heading,
              notesCount: notesCount,
              tasksCount: tasksCount,
              onMenu: withMenu ? () => taps.add('menu') : null,
              menuDot: dot,
              streak: streak,
              user: signedIn,
              onSettings: () => taps.add('settings'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return taps;
  }

  Color? ink(WidgetTester tester, Finder title, String label) => tester
      .widget<Text>(find.descendant(of: title, matching: find.text(label)))
      .style
      ?.color;

  for (final count in [1, 37, 999]) {
    testWidgets('☰ leads the row, and Notes $count follows it as the only '
        'title', (tester) async {
      await pumpHeader(tester, notesCount: count, width: 430);

      final notes = tester.getRect(notesTitle);
      final figures = tester.getRect(notesCount);
      expect(tester.widget<Text>(notesCount).data, '$count');
      expect(find.byType(CountBadge), findsNothing, reason: 'plain figures');
      expect(tester.getRect(menu), const Rect.fromLTWH(6, 2, 44, 44));
      expect(notes.left, 50, reason: 'just after ☰');
      expect(figures.right, moreOrLessEquals(notes.right));
      expect(find.text('Notebooks'), findsNothing, reason: 'no title pair');
      expect(tester.getSize(find.byType(PhoneHomeHeader)).height, 48);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets("a title's words sit 2 under the top of its 44, and its count "
      'is plain 13 / 16 figures in the quiet grey, as 2MND-0 draws them', (
    tester,
  ) async {
    await pumpHeader(tester, width: 430);
    final box = tester.getRect(notesTitle);
    expect(box.height, 44);
    final words = tester.getRect(
      find.descendant(of: notesTitle, matching: find.text('Notes')),
    );
    expect(words.top - box.top, 2);
    expect(ink(tester, notesTitle, 'Notes'), palette().textHeading);
    final count = tester.widget<Text>(notesCount).style!;
    expect(count.fontSize, 13);
    expect(count.height, 16 / 13);
    expect(count.color, KapyTheme.darkPalette.textQuiet);
  });

  testWidgets('☰ is a 44 pt button that opens the sidebar, and the title is '
      'a heading that reads its count', (tester) async {
    final semantics = tester.ensureSemantics();
    final taps = await pumpHeader(tester, width: 430);
    await tester.tap(menu);
    await tester.tap(notesTitle);
    expect(taps, ['menu'], reason: 'the title opens nothing');
    expect(
      tester.getSemantics(menu),
      matchesSemantics(label: 'Notebooks', isButton: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(notesTitle),
      matchesSemantics(label: 'Notes, 37', isHeader: true),
    );

    await pumpHeader(
      tester,
      width: 320,
      scale: 1.3,
      notesCount: 12840,
      streak: const WritingStreak(days: 365, wroteToday: true),
    );
    expect(notesCount, findsNothing);
    expect(
      tester.getSemantics(notesTitle),
      matchesSemantics(label: 'Notes', isHeader: true),
      reason: 'a count with no room is gone from what is heard too',
    );
    semantics.dispose();
  });

  testWidgets("Shared's news is a dot on ☰, on Notes and on Tasks alike", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    for (final heading in PhoneHeading.values) {
      await pumpHeader(tester, heading: heading, dot: true);
      expect(menuDot, findsOneWidget);
      expect(tester.getSize(menuDot), const Size.square(9));
      expect(
        ((tester.widget<Container>(menuDot).decoration! as BoxDecoration))
            .color,
        waitingMarker,
      );
      final icon = tester.getRect(
        find.descendant(
          of: menu,
          matching: findKapyIcon(KapyIcons.menuRounded),
        ),
      );
      final mark = tester.getRect(menuDot);
      expect(mark.center.dx, greaterThan(icon.center.dx));
      expect(mark.center.dy, lessThan(icon.center.dy));
      expect(find.bySemanticsLabel('Notebooks, new in Shared'), findsOneWidget);
    }
    await pumpHeader(tester);
    expect(menuDot, findsNothing, reason: 'nothing waiting');
    semantics.dispose();
  });

  testWidgets("Tasks' tab has its one title with its count, at Notes' "
      'place', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpHeader(tester);
    final notes = tester.getRect(
      find.descendant(of: notesTitle, matching: find.text('Notes')),
    );

    final taps = await pumpHeader(tester, heading: PhoneHeading.tasks);
    expect(notesTitle, findsNothing);
    expect(ink(tester, tasksTitle, 'Tasks'), palette().textHeading);
    expect(find.descendant(of: tasksTitle, matching: find.text('6')), findsOne);
    final tasks = tester.getRect(
      find.descendant(of: tasksTitle, matching: find.text('Tasks')),
    );
    expect(tasks.left, notes.left);
    expect(tasks.bottom, notes.bottom, reason: 'the same baseline and size');
    await tester.tap(tasksTitle);
    expect(taps, isEmpty);
    expect(
      tester.getSemantics(tasksTitle),
      matchesSemantics(label: 'Tasks, 6', isHeader: true),
    );
    semantics.dispose();
  });

  testWidgets('without ☰, as the regular layout has the notebooks on its '
      'rail, Notes starts at the 20 pt inset', (tester) async {
    await pumpHeader(tester, withMenu: false);
    expect(menu, findsNothing);
    expect(tester.getRect(notesTitle).left, 20);
  });

  group('with no room', () {
    Size wordsOf(WidgetTester tester, Finder title, String label) => tester
        .getRect(find.descendant(of: title, matching: find.text(label)))
        .size;

    /// The title on one line with every letter laid out, after ☰ and
    /// before the streak.
    void expectWhole(WidgetTester tester) {
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(of: notesTitle, matching: find.text('Notes')),
      );
      expect(words.didExceedMaxLines, isFalse);
      expect(
        words.size.width,
        greaterThanOrEqualTo(
          words.getMaxIntrinsicWidth(double.infinity) - 0.01,
        ),
        reason: 'Notes is cut',
      );
      expect(
        tester.getRect(notesTitle).left,
        greaterThanOrEqualTo(tester.getRect(menu).right),
      );
      if (streakMark.evaluate().isNotEmpty) {
        expect(
          tester.getRect(notesTitle).right,
          lessThanOrEqualTo(tester.getRect(streakMark).left),
        );
      }
    }

    // KAP-859: on a phone a tap on the flame opens the same card, under it
    // and on the screen.
    testWidgets('a tap on the flame opens the streak card under it', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpHeader(
        tester,
        streak: const WritingStreak(days: 12, wroteToday: true),
      );
      await tester.tap(streakMark);
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('streak-card'));
      expect(card, findsOneWidget);
      expect(find.text('12 days in a row'), findsOneWidget);
      final rect = tester.getRect(card);
      expect(rect.top, greaterThan(tester.getRect(streakMark).bottom));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(393));
      expect(
        find.descendant(of: streakMark, matching: find.byType(Tooltip)),
        findsNothing,
        reason: 'no hover on a phone',
      );
    });

    testWidgets('with room, the streak is still only its number', (
      tester,
    ) async {
      await pumpHeader(
        tester,
        width: 430,
        streak: const WritingStreak(days: 12, wroteToday: true),
      );
      expect(
        find.descendant(of: streakMark, matching: find.text('12')),
        findsOne,
      );
      expect(
        find.descendant(of: streakMark, matching: find.textContaining('day')),
        findsNothing,
      );
    });

    testWidgets('from 320 to 440 pt the count is always the first to go: '
        'wherever it shows, the title is at its full size', (tester) async {
      for (final days in [null, 1, 12, 365]) {
        final streak = days == null
            ? null
            : WritingStreak(days: days, wroteToday: true);
        await pumpHeader(tester, width: 1000, streak: streak);
        final notes = wordsOf(tester, notesTitle, 'Notes');
        var shown = false;
        for (var width = 320.0; width <= 440; width += 4) {
          await pumpHeader(
            tester,
            width: width,
            notesCount: 1284,
            streak: streak,
          );
          final counted = notesCount.evaluate().isNotEmpty;
          expect(
            counted || !shown,
            isTrue,
            reason: 'once shown, wider keeps it ($days days, $width)',
          );
          shown = counted;
          if (!counted) continue;
          expect(
            wordsOf(tester, notesTitle, 'Notes'),
            notes,
            reason: '$days days, $width',
          );
        }
        expect(shown, isTrue, reason: 'it fits by 440 ($days days)');
      }
    });

    for (final scale in [1.0, 1.3, 3.1]) {
      for (final width in [320.0, 375.0, 430.0]) {
        testWidgets('at $width pt and $scale× text with a 365-day streak, '
            '☰, Notes and the streak never overlap, wrap or get cut', (
          tester,
        ) async {
          await pumpHeader(
            tester,
            width: width,
            scale: scale,
            notesCount: 1284,
            streak: const WritingStreak(days: 365, wroteToday: true),
          );
          expect(tester.takeException(), isNull);
          expectWhole(tester);
          expect(tester.getRect(menu).left, 6);
        });
      }
    }
  });

  testWidgets('S ends the row at the 20 pt inset, opens Settings, and the '
      'streak sits 12 pt before it', (tester) async {
    final taps = await pumpHeader(tester);

    expect(tester.getSize(circle), const Size(32, 32));
    expect(tester.getTopRight(circle).dx, 393 - 20);
    expect(find.descendant(of: avatar, matching: find.text('S')), findsOne);
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);

    final flame = find.descendant(
      of: streakMark,
      matching: findKapyIcon(KapyIcons.fireOutlined),
    );
    expect(
      tester.widget<KapyIcon>(flame).color,
      KapyTheme.dark().colorScheme.error,
    );
    expect(find.descendant(of: streakMark, matching: find.text('1')), findsOne);
    expect(
      tester.getTopLeft(circle).dx - tester.getTopRight(streakMark).dx,
      12,
    );
    expect(tester.getCenter(streakMark).dy, tester.getCenter(circle).dy);

    await tester.tap(avatar);
    expect(taps, ['settings']);
  });

  testWidgets('S takes a tap anywhere in 44 pt round its 32 pt circle, '
      'without moving it', (tester) async {
    final taps = await pumpHeader(tester);
    final target = tester.getRect(avatar);
    expect(target.size, const Size(44, 44));
    expect(target.center, tester.getCenter(circle));
    expect(target.right, 393 - 14);

    await tester.tapAt(target.topLeft + const Offset(1, 1));
    await tester.tapAt(target.bottomRight - const Offset(1, 1));
    expect(taps, ['settings', 'settings']);
  });

  testWidgets('signed out, S is the quiet account mark and still opens '
      'Settings', (tester) async {
    final taps = await pumpHeader(tester, signedIn: null);

    expect(
      find.descendant(
        of: avatar,
        matching: findKapyIcon(KapyIcons.accountCircleOutlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: avatar, matching: find.byType(Text)),
      findsNothing,
    );
    expect(find.byTooltip('Settings'), findsOneWidget);
    await tester.tap(avatar);
    expect(taps, ['settings']);
  });

  testWidgets(
    'a run of days reads as its bare number, and one waiting on today '
    'keeps its red flame',
    (tester) async {
      await pumpHeader(
        tester,
        streak: const WritingStreak(days: 3, wroteToday: false),
      );
      final flame = find.descendant(
        of: streakMark,
        matching: findKapyIcon(KapyIcons.fireOutlined),
      );
      expect(
        find.descendant(of: streakMark, matching: find.text('3')),
        findsOne,
      );
      expect(
        tester.widget<KapyIcon>(flame).color,
        KapyTheme.dark().colorScheme.error,
      );
      expect(find.byTooltip('Write today to keep your 3-day streak'), findsOne);
    },
  );

  testWidgets('a screen reader hears the full streak, not the bare number', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpHeader(
      tester,
      streak: const WritingStreak(days: 3, wroteToday: true),
    );
    expect(find.bySemanticsLabel('3-day writing streak'), findsOneWidget);
    handle.dispose();
  });

  for (final streak in [
    null,
    const WritingStreak(days: 0, wroteToday: false),
  ]) {
    testWidgets('no streak shows nothing before S ($streak)', (tester) async {
      await pumpHeader(tester, streak: streak);
      expect(streakMark, findsNothing);
      expect(findKapyIcon(KapyIcons.fireOutlined), findsNothing);
      expect(tester.getTopRight(circle).dx, 393 - 20);
    });
  }

  for (final scale in [1.0, 1.3, 3.1]) {
    testWidgets('an SE fits the row at $scale× text with the longest of '
        'everything', (tester) async {
      await pumpHeader(
        tester,
        notesCount: 999,
        tasksCount: 99,
        width: 375,
        scale: scale,
        streak: const WritingStreak(days: 365, wroteToday: true),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getTopRight(circle).dx, 375 - 20);
      expect(
        tester.getTopLeft(circle).dx - tester.getRect(streakMark).right,
        greaterThanOrEqualTo(12),
      );
      expect(
        tester.getRect(streakMark).left,
        greaterThanOrEqualTo(tester.getRect(notesTitle).left),
      );
    });
  }
}
