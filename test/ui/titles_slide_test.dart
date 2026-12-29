// Tasks' and Calendar's titles and Calendar's own controls in the row while
// the list slides open or shut on a computer (KAP-1058): what the row holds
// is decided by its width once the list has settled, from the first frame
// to the last. Opening, the title goes with the list, never a step ahead of
// it; shutting, it takes its settled place at once, as before.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/split_view.dart' show PageStart;
import 'package:material_ui/material_ui.dart';

import '../golden_test.dart' show goldenPrefs, pumpForGolden;
import '../test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  final bar = find.byKey(const ValueKey('page-toolbar'));

  /// Each line of text in the row, by its words, with its left edge.
  Map<String, double> row(WidgetTester tester) => {
    for (final element
        in find
            .descendant(of: bar.first, matching: find.byType(RichText))
            .evaluate())
      if ((element.widget as RichText).text.toPlainText().trim()
          case final words when words.runes.length > 1)
        words: tester
            .getRect(find.byElementPredicate((each) => each == element))
            .left,
  };

  for (final (space, title) in [
    ('tasks', 'Today'),
    ('calendar', 'Tuesday 1 September'),
  ]) {
    for (final width in [1200.0, 900.0]) {
      for (final opening in [true, false]) {
        testWidgets('${width.toInt()} wide, the list sliding '
            '${opening ? 'open' : 'shut'}, $space\'s row holds what it '
            'holds once the list has settled, and its title '
            '${opening ? 'goes with the list' : 'takes its place at once'}', (
          tester,
        ) async {
          await pumpForGolden(
            tester,
            size: Size(width, 800),
            brightness: Brightness.dark,
            platform: TargetPlatform.macOS,
            sidebarVisible: !opening,
            withTasks: true,
          );
          await tester.tap(find.byKey(ValueKey('rail-$space')));
          await tester.pumpAndSettle();
          double start() =>
              tester.widget<PageStart>(find.byType(PageStart)).start;
          final frames = <(Map<String, double>, double)>[
            (row(tester), start()),
          ];
          goldenPrefs.toggleSidebar();
          for (var i = 0; i < 90; i++) {
            await tester.pump(const Duration(milliseconds: 1000 ~/ 60));
            frames.add((row(tester), start()));
          }
          await tester.pumpAndSettle();
          final (settled, _) = (row(tester), start());
          expect(settled.keys, contains(title));
          for (var i = 1; i < frames.length; i++) {
            final (words, at) = frames[i];
            final (wordsBefore, atBefore) = frames[i - 1];
            expect(
              words.keys.toSet(),
              settled.keys.toSet(),
              reason: 'the row changed what it holds in frame $i',
            );
            if (opening) {
              expect(
                (words[title]! - wordsBefore[title]!).abs(),
                lessThanOrEqualTo((at - atBefore).abs() + 1),
                reason: 'the title stepped ahead of the list in frame $i',
              );
            } else {
              expect(
                words[title],
                moreOrLessEquals(settled[title]!, epsilon: 1),
                reason: 'the title moved after frame 1, in frame $i',
              );
            }
          }
        });
      }
    }
  }

  for (final opening in [true, false]) {
    testWidgets('900 wide, the list sliding ${opening ? 'open' : 'shut'}, '
        'Week shows the days it shows once the list has settled, from the '
        'first frame (KAP-1076)', (tester) async {
      await pumpForGolden(
        tester,
        size: const Size(900, 800),
        brightness: Brightness.dark,
        platform: TargetPlatform.macOS,
        sidebarVisible: !opening,
        withTasks: true,
      );
      await tester.tap(find.byKey(const ValueKey('rail-calendar')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.pumpAndSettle();
      int days() => find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                RegExp(
                  r'^calendar-week-day-\d+$',
                ).hasMatch((widget.key! as ValueKey<String>).value),
          )
          .evaluate()
          .length;
      final before = days();
      final frames = <int>[];
      goldenPrefs.toggleSidebar();
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 1000 ~/ 60));
        frames.add(days());
      }
      await tester.pumpAndSettle();
      final settled = days();
      expect(before, opening ? 7 : 3);
      expect(settled, opening ? 3 : 7);
      expect(frames, everyElement(settled));
    });
  }
}
