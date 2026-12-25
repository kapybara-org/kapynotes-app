import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/layout_prefs.dart' show LayoutPrefs;
import 'package:kapy_notes/ui/chrome_capsule.dart' show ChromeCapsule;
import 'package:kapy_notes/ui/note_tabs.dart' show NoteTabRow;
import 'package:kapy_notes/ui/page_toolbar.dart' show RowInset;
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import '../golden_test.dart' show goldenNotes, goldenPrefs, pumpForGolden;
import '../test_fonts.dart';

/// KAP-972: the tab in front keeps its note's name at every width, the
/// other open notes stay a tap away, and the day, the calendar and More
/// stay in the row.
void main() {
  setUpAll(loadTestFonts);

  const short = 'Today';
  const long = 'Quarterly planning with the whole design team';
  const behind = ['Groceries', 'Reading list for the long winter break'];

  Finder key(String value) => find.byKey(ValueKey(value));

  Finder rowOf(String name) => find
      .ancestor(
        of: find.textContaining(name.substring(0, 9), findRichText: true),
        matching: find.byType(NoteRow),
      )
      .first;

  /// The app at [size] with "Lisbon trip budget" pinned and "Today" open,
  /// [front] in front, and with [five] five notes open in all.
  Future<void> pump(
    WidgetTester tester, {
    required Size size,
    required TargetPlatform platform,
    Brightness brightness = Brightness.light,
    bool listOpen = true,
    String front = short,
    bool five = false,
  }) async {
    await pumpForGolden(
      tester,
      size: size,
      brightness: brightness,
      platform: platform,
      withPinnedNote: true,
    );
    // Opening a note from the list on a tablet gives it a tab of its own.
    final opened = [if (front != short) front];
    final shut = [
      if (five) ...[if (front == short) long, ...behind],
    ];
    for (final name in [...opened, ...shut]) {
      goldenNotes.create(body: '$name\nA line under it');
    }
    await tester.pumpAndSettle();
    for (final name in opened) {
      await tester.tap(rowOf(name));
      await tester.pumpAndSettle();
    }
    for (final name in shut) {
      await tester.tap(
        rowOf(name),
        buttons: kMiddleMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }
    if (!listOpen) {
      goldenPrefs.toggleSidebar();
      await tester.pumpAndSettle();
    }
  }

  NoteTabRow row(WidgetTester tester) =>
      tester.widget<NoteTabRow>(find.byType(NoteTabRow));

  /// Checks the row as KAP-972 asks, with at least [count] notes open;
  /// without [calendar], the calendar's button may wait in More.
  void expectNamed(
    WidgetTester tester, {
    required int count,
    bool calendar = true,
  }) {
    final tabs = row(tester).tabs;
    expect(tabs.length, greaterThanOrEqualTo(count));
    final open = tabs.firstWhere((tab) => tab.id == row(tester).activeId);

    // The open tab's name, whole or cut short with …, never gone.
    final name = find.descendant(
      of: find.byType(NoteTabRow),
      matching: find.text(open.title),
    );
    expect(name, findsOneWidget, reason: 'the open tab shows its name');
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: name, matching: find.byType(RichText)),
    );
    final whole = paragraph.getMaxIntrinsicWidth(double.infinity);
    expect(
      paragraph.size.width,
      greaterThanOrEqualTo(math.min(whole, NoteTabRow.minLabelWidth) - 0.5),
      reason: '"${open.title}" is cut to nothing',
    );

    // Every other open note is a tab of its own or counted in "+N".
    final folded = key('note-tabs-folded').evaluate().isNotEmpty;
    if (!folded) {
      final shown = [
        for (final tab in tabs)
          if (key('note-tab-${tab.id}').evaluate().isNotEmpty) tab,
      ];
      final more = find.descendant(
        of: key('note-tabs-more'),
        matching: find.byType(Text),
      );
      final counted = more.evaluate().isEmpty
          ? 0
          : int.parse(
              tester.widget<Text>(more.first).data!.replaceFirst('+', ''),
            );
      expect(shown, contains(open));
      expect(
        shown.length + counted,
        tabs.length,
        reason: 'a tab is out of reach',
      );
      expect(
        key('close-tab-${open.id}'),
        findsOneWidget,
        reason: 'the open tab keeps its ×',
      );
    }

    // The day, the calendar and More stay, and nothing lies over them.
    for (final kept in [
      'day-strip-date',
      if (calendar) 'page-calendar',
      'page-more',
    ]) {
      expect(key(kept), findsOneWidget, reason: kept);
    }
    final actions = tester.getRect(key('page-actions'));
    final capsules = tester.getRect(
      find
          .descendant(
            of: find.byType(NoteTabRow),
            matching: find.byType(ChromeCapsule),
          )
          .first,
    );
    final window = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(capsules.right, lessThanOrEqualTo(window.width + 0.5));
    if (key('page-tabs-row').evaluate().isEmpty) {
      expect(
        capsules.right,
        lessThanOrEqualTo(tester.getRect(key('day-strip-date')).left),
        reason: 'the tabs run into the day',
      );
    } else {
      expect(
        capsules.top,
        greaterThanOrEqualTo(actions.bottom),
        reason: 'the tabs\' own row lies under the toolbar\'s',
      );
    }
  }

  group('on an iPad', () {
    for (final width in [744.0, 820.0, 834.0, 1024.0]) {
      for (final listOpen in [true, false]) {
        for (final five in [false, true]) {
          for (final front in [short, long]) {
            for (final brightness in Brightness.values) {
              testWidgets(
                '${width.toInt()} wide, the list ${listOpen ? 'open' : 'closed'}, '
                '${five ? 5 : 2} notes open, "$front" in front, '
                '${brightness.name}',
                (tester) async {
                  await pump(
                    tester,
                    size: Size(width, 1133),
                    platform: TargetPlatform.iOS,
                    brightness: brightness,
                    listOpen: listOpen,
                    front: front,
                    five: five,
                  );
                  expectNamed(tester, count: five ? 5 : 2);
                },
              );
            }
          }
        }
      }
    }

    testWidgets('upright with the list open the tabs take a row of their '
        'own, and both notes show their names, as on 1.35', (tester) async {
      await pump(
        tester,
        size: const Size(744, 1133),
        platform: TargetPlatform.iOS,
      );
      expect(key('page-tabs-row'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.text('Lisbon trip budget'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.text(short),
        ),
        findsOneWidget,
      );

      // The note starts under both rows.
      final title = tester.getRect(find.text('Today').last);
      expect(
        title.top,
        greaterThanOrEqualTo(tester.getRect(key('page-tabs-row')).bottom),
      );

      // Hiding the list gives the tabs the toolbar's row back.
      goldenPrefs.toggleSidebar();
      await tester.pumpAndSettle();
      expect(key('page-tabs-row'), findsNothing);
    });

    testWidgets('with five open upright, the ones that don\'t fit open from '
        '"+N"', (tester) async {
      await pump(
        tester,
        size: const Size(744, 1133),
        platform: TargetPlatform.iOS,
        front: long,
        five: true,
      );
      await tester.tap(key('note-tabs-more'));
      await tester.pumpAndSettle();
      final tabs = row(tester).tabs;
      final listed = [
        for (final tab in tabs)
          if (key('more-tab-${tab.id}').evaluate().isNotEmpty) tab,
      ];
      expect(listed, isNotEmpty);
      final pick = listed.first;
      await tester.tap(key('more-tab-${pick.id}'));
      await tester.pumpAndSettle();
      expect(row(tester).activeId, pick.id);
      expectNamed(tester, count: 5);
    });
  });

  group('at every width (KAP-972)', () {
    for (final listOpen in [true, false]) {
      testWidgets('the page starts under the toolbar, its tabs\' own row '
          'too, and the way back to the list stays (list '
          '${listOpen ? 'open' : 'hidden'})', (tester) async {
        await pump(
          tester,
          size: const Size(1200, 760),
          platform: TargetPlatform.macOS,
          front: long,
          five: true,
          listOpen: listOpen,
        );
        var below = 0;
        for (
          var width = 1200.0;
          width >= LayoutPrefs.minimumWindowSize.width;
          width -= 10
        ) {
          tester.view.physicalSize = Size(width, 760);
          await tester.pumpAndSettle();
          final toolbar = tester.getRect(key('page-toolbar'));
          final inset = tester
              .widgetList<RowInset>(find.byType(RowInset))
              .map((inset) => inset.top)
              .reduce(math.max);
          expect(
            inset,
            closeTo(toolbar.bottom, 0.5),
            reason:
                'at $width the page starts at $inset, not under the '
                'toolbar at ${toolbar.bottom}',
          );
          if (key('page-tabs-row').evaluate().isNotEmpty) below++;
          // Beside the right end or in a row of their own, the tabs
          // keep the open one's name, the count and +, unfolded.
          expect(
            key('note-tabs-folded'),
            findsNothing,
            reason: 'at $width the tabs fold',
          );
          if (!listOpen) {
            expect(key('page-show-list'), findsOneWidget, reason: '$width');
            expect(key('page-new'), findsOneWidget, reason: '$width');
          }
        }
        expect(below, greaterThan(0), reason: 'the tabs never took a row');
      });
    }
  });

  group('in a narrow window', () {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      for (final (width, listOpen) in [(760.0, true), (400.0, false)]) {
        for (final front in [short, long]) {
          testWidgets(
            'on ${platform.name}, ${width.toInt()} wide with the list '
            '${listOpen ? 'open' : 'hidden'}, "$front" in front',
            (tester) async {
              await pump(
                tester,
                size: const Size(1200, 760),
                platform: platform,
                front: front,
                five: true,
              );
              if (!listOpen) {
                goldenPrefs.toggleSidebar();
                await tester.pumpAndSettle();
              }
              tester.view.physicalSize = Size(width, 760);
              await tester.pumpAndSettle();
              // Beside the caption buttons of so narrow a window, the
              // calendar waits in More, as it always has.
              expectNamed(
                tester,
                count: 5,
                calendar: platform != TargetPlatform.windows || width > 500,
              );
            },
          );
        }
      }
    }
  });
}
