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
  final foldersTitle = find.byKey(const ValueKey('home-title-folders'));
  final tasksTitle = find.byKey(const ValueKey('home-title-tasks'));
  final foldersDot = find.byKey(const ValueKey('home-title-folders-dot'));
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
    bool withFolders = true,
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
              onNotes: () => taps.add('notes'),
              onFolders: withFolders ? () => taps.add('folders') : null,
              foldersDot: dot,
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

  double countOpacity(WidgetTester tester) => tester
      .widget<Opacity>(
        find.ancestor(of: notesCount, matching: find.byType(Opacity)).first,
      )
      .opacity;

  for (final count in [1, 37, 999]) {
    testWidgets('Notes $count starts at the 20 pt inset and Folders sits '
        '16 pt after its count, as the board draws it', (tester) async {
      // 430 wide, where the count fits beside Notebooks and the streak.
      await pumpHeader(tester, notesCount: count, width: 430);

      final notes = tester.getRect(notesTitle);
      final figures = tester.getRect(notesCount);
      expect(tester.widget<Text>(notesCount).data, '$count');
      expect(find.byType(CountBadge), findsNothing, reason: 'plain figures');
      expect(notes.left, 20);
      expect(figures.right, moreOrLessEquals(notes.right));
      expect(tester.getRect(foldersTitle).left - figures.right, 16);
      expect(tester.getSize(find.byType(PhoneHomeHeader)).height, 48);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the heading on screen is bright and the other waits quieter; '
      "on Folders, Notes keeps its count beside it, dimmed with it, so the "
      'headings sit close and neither moves', (tester) async {
    await pumpHeader(tester, width: 430);
    expect(ink(tester, notesTitle, 'Notes'), palette().textHeading);
    expect(ink(tester, foldersTitle, 'Notebooks'), palette().textQuiet);
    expect(countOpacity(tester), 1);
    final notesLeft = tester.getRect(notesTitle).left;
    final foldersLeft = tester.getRect(foldersTitle).left;

    await pumpHeader(tester, heading: PhoneHeading.folders, width: 430);
    expect(ink(tester, foldersTitle, 'Notebooks'), palette().textHeading);
    expect(ink(tester, notesTitle, 'Notes'), palette().textQuiet);
    expect(tester.widget<Text>(notesCount).data, '37');
    expect(countOpacity(tester), 0.55);
    expect(tester.getRect(notesTitle).left, notesLeft);
    expect(tester.getRect(foldersTitle).left, foldersLeft);
    expect(
      tester.getRect(foldersTitle).left - tester.getRect(notesCount).right,
      16,
      reason: 'the normal gap between headings',
    );
  });

  testWidgets('Folders has no count of its own', (tester) async {
    await pumpHeader(tester, heading: PhoneHeading.folders);
    expect(
      find.byKey(const ValueKey('phone-title-count-Folders')),
      findsNothing,
    );
    expect(
      find.descendant(of: foldersTitle, matching: find.byType(Text)),
      findsOneWidget,
    );
  });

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
    final count = tester.widget<Text>(notesCount).style!;
    expect(count.fontSize, 13);
    expect(count.height, 16 / 13);
    expect(count.color, KapyTheme.darkPalette.textQuiet);
  });

  testWidgets('each heading is at least 44 pt tall to tap, and a tap asks '
      'for it', (tester) async {
    final semantics = tester.ensureSemantics();
    final taps = await pumpHeader(tester, width: 430);
    expect(tester.getSize(notesTitle).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(foldersTitle).height, greaterThanOrEqualTo(44));
    await tester.tap(foldersTitle);
    await tester.tap(notesTitle);
    expect(taps, ['folders', 'notes']);
    expect(
      tester.getSemantics(notesTitle),
      matchesSemantics(
        label: 'Notes, 37',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(foldersTitle),
      matchesSemantics(
        label: 'Notebooks',
        isButton: true,
        hasSelectedState: true,
        hasTapAction: true,
      ),
    );

    await pumpHeader(tester);
    expect(notesCount, findsNothing);
    expect(
      tester.getSemantics(notesTitle),
      matchesSemantics(
        label: 'Notes',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
      ),
      reason: 'a count with no room is gone from what is heard too',
    );
    expect(tester.getSize(notesTitle).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(foldersTitle).height, greaterThanOrEqualTo(44));
    semantics.dispose();
  });

  testWidgets("Shared's news is a dot after Folders while Notes is on "
      "screen, and on Folders it is left to Shared's tile", (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpHeader(tester, dot: true);
    expect(foldersDot, findsOneWidget);
    expect(tester.getSize(foldersDot), const Size.square(7));
    expect(
      (tester.widget<Container>(foldersDot).decoration! as BoxDecoration).color,
      waitingMarker,
    );
    final words = tester.getRect(
      find.descendant(of: foldersTitle, matching: find.text('Notebooks')),
    );
    final mark = tester.getRect(foldersDot);
    expect(mark.left, greaterThan(words.right));
    expect(mark.center.dy, lessThan(words.center.dy));
    expect(find.bySemanticsLabel('Notebooks, new in Shared'), findsOneWidget);

    await pumpHeader(tester, heading: PhoneHeading.folders, dot: true);
    expect(foldersDot, findsNothing);
    await pumpHeader(tester);
    expect(foldersDot, findsNothing, reason: 'nothing waiting');
    semantics.dispose();
  });

  testWidgets("Tasks' tab has its one title with its count, at Notes' "
      'place, and nothing to turn to', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpHeader(tester);
    final notes = tester.getRect(
      find.descendant(of: notesTitle, matching: find.text('Notes')),
    );

    final taps = await pumpHeader(tester, heading: PhoneHeading.tasks);
    expect(notesTitle, findsNothing);
    expect(foldersTitle, findsNothing);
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
      matchesSemantics(
        label: 'Tasks, 6',
        isHeader: true,
        hasSelectedState: true,
        isSelected: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('without Folders, as the regular layout has it on its rail, '
      'there is only Notes', (tester) async {
    await pumpHeader(tester, withFolders: false);
    expect(notesTitle, findsOneWidget);
    expect(foldersTitle, findsNothing);
  });

  group('with no room', () {
    Size wordsOf(WidgetTester tester, Finder title, String label) => tester
        .getRect(find.descendant(of: title, matching: find.text(label)))
        .size;

    /// Notes before Notebooks before the streak, none over another, and each
    /// name on one line with every letter laid out.
    void expectApartAndWhole(WidgetTester tester) {
      for (final (title, label) in [
        (notesTitle, 'Notes'),
        (foldersTitle, 'Notebooks'),
      ]) {
        final words = tester.renderObject<RenderParagraph>(
          find.descendant(of: title, matching: find.text(label)),
        );
        expect(words.didExceedMaxLines, isFalse, reason: label);
        expect(
          words.size.width,
          greaterThanOrEqualTo(
            words.getMaxIntrinsicWidth(double.infinity) - 0.01,
          ),
          reason: '$label is cut',
        );
      }
      expect(
        tester.getRect(notesTitle).right,
        lessThanOrEqualTo(tester.getRect(foldersTitle).left),
      );
      if (streakMark.evaluate().isNotEmpty) {
        expect(
          tester.getRect(foldersTitle).right,
          lessThanOrEqualTo(tester.getRect(streakMark).left),
        );
      }
    }

    testWidgets('at 393 pt, 1,284 notes and a 12-day streak, the streak '
        'stays a number, the count goes, and the headings shrink together, '
        'whole and apart, only as far as they must', (tester) async {
      await pumpHeader(
        tester,
        width: 1000,
        streak: const WritingStreak(days: 12, wroteToday: true),
      );
      final notesNatural = wordsOf(tester, notesTitle, 'Notes');
      final natural = wordsOf(tester, foldersTitle, 'Notebooks');

      await pumpHeader(
        tester,
        notesCount: 1284,
        streak: const WritingStreak(days: 12, wroteToday: true),
      );
      expect(
        find.descendant(of: streakMark, matching: find.text('12')),
        findsOne,
      );
      expect(notesCount, findsNothing);
      final shrunk =
          wordsOf(tester, foldersTitle, 'Notebooks').width / natural.width;
      expect(shrunk, lessThan(1));
      expect(shrunk, greaterThan(0.98));
      expect(
        wordsOf(tester, notesTitle, 'Notes').width / notesNatural.width,
        moreOrLessEquals(shrunk, epsilon: 0.001),
      );
      expectApartAndWhole(tester);
      expect(tester.takeException(), isNull);
    });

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

    testWidgets('narrower still, at 375 pt with a 365-day streak, the count '
        'is gone and the headings shrink further, together, whole and '
        'apart', (tester) async {
      const streak = WritingStreak(days: 365, wroteToday: true);
      await pumpHeader(tester, width: 1000, streak: streak);
      final notesNatural = wordsOf(tester, notesTitle, 'Notes');
      final natural = wordsOf(tester, foldersTitle, 'Notebooks');
      await pumpHeader(tester, width: 375, notesCount: 1284, streak: streak);
      expect(
        find.descendant(of: streakMark, matching: find.text('365')),
        findsOne,
      );
      expect(notesCount, findsNothing);
      final shrunk =
          wordsOf(tester, foldersTitle, 'Notebooks').width / natural.width;
      expect(shrunk, lessThan(0.9));
      expect(
        wordsOf(tester, notesTitle, 'Notes').width / notesNatural.width,
        moreOrLessEquals(shrunk, epsilon: 0.001),
      );
      expectApartAndWhole(tester);
    });

    for (final (days, from) in [
      (null, 378.0),
      (1, 410.0),
      (12, 418.0),
      (365, 426.0),
    ]) {
      testWidgets("Notes' count shows from $from pt with "
          "${days == null ? 'no' : 'a $days-day'} streak, and 2 pt narrower "
          'it goes while both headings keep their size', (tester) async {
        final streak = days == null
            ? null
            : WritingStreak(days: days, wroteToday: true);
        await pumpHeader(tester, width: 1000, streak: streak);
        final natural = wordsOf(tester, foldersTitle, 'Notebooks');

        await pumpHeader(tester, width: from, streak: streak);
        expect(tester.widget<Text>(notesCount).data, '37');
        expect(wordsOf(tester, foldersTitle, 'Notebooks'), natural);
        expectApartAndWhole(tester);

        await pumpHeader(tester, width: from - 2, streak: streak);
        expect(notesCount, findsNothing);
        expect(wordsOf(tester, foldersTitle, 'Notebooks'), natural);
        expectApartAndWhole(tester);
      });
    }

    testWidgets('from 320 to 440 pt the count is always the first to go: '
        'wherever it shows, both headings are at their full size', (
      tester,
    ) async {
      for (final days in [null, 1, 12, 365]) {
        final streak = days == null
            ? null
            : WritingStreak(days: days, wroteToday: true);
        await pumpHeader(tester, width: 1000, streak: streak);
        final notes = wordsOf(tester, notesTitle, 'Notes');
        final notebooks = wordsOf(tester, foldersTitle, 'Notebooks');
        var shown = false;
        for (var width = 320.0; width <= 440; width++) {
          await pumpHeader(tester, width: width, streak: streak);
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
          expect(
            wordsOf(tester, foldersTitle, 'Notebooks'),
            notebooks,
            reason: '$days days, $width',
          );
        }
        expect(shown, isTrue, reason: 'it fits by 440 ($days days)');
      }
    });

    for (final scale in [1.0, 1.3, 3.1]) {
      for (final width in [320.0, 375.0, 393.0]) {
        for (final days in [12, 365]) {
          testWidgets('at $width pt, $scale× text and a $days-day streak, '
              'Notes and Notebooks never overlap, wrap or get cut, and '
              'shrink by the same amount', (tester) async {
            final streak = WritingStreak(days: days, wroteToday: true);
            await pumpHeader(tester, width: 1000, scale: scale, streak: streak);
            final notes = wordsOf(tester, notesTitle, 'Notes');
            final notebooks = wordsOf(tester, foldersTitle, 'Notebooks');
            await pumpHeader(
              tester,
              width: width,
              scale: scale,
              notesCount: 1284,
              streak: streak,
            );
            expect(tester.takeException(), isNull);
            expectApartAndWhole(tester);
            expect(
              wordsOf(tester, notesTitle, 'Notes').width / notes.width,
              moreOrLessEquals(
                wordsOf(tester, foldersTitle, 'Notebooks').width /
                    notebooks.width,
                epsilon: 0.001,
              ),
            );
            expect(tester.getRect(notesTitle).left, moreOrLessEquals(20));
          });
        }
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
        heading: PhoneHeading.folders,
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
        greaterThanOrEqualTo(tester.getRect(foldersTitle).right + 12),
      );
    });
  }
}
