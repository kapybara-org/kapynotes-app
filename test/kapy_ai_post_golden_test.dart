import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart' show kapyText;
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_post.dart';
import 'package:material_ui/material_ui.dart';

import 'post_marks.dart';
import 'test_fonts.dart';

/// Posts from a day (KAP-1079), as pictures: My day's Make a post, first
/// with its cost, on a computer and a phone; the choice of network with
/// each network's own mark; and a sentence its note doesn't hold, marked
/// "Not in your note", with the quiet Another post row under it.
void main() {
  setUpAll(loadTestFonts);

  const day =
      'My day\nRan 5k after work, first run in a while. The team shipped the '
      'export fix before lunch.';

  testWidgets('the four networks keep their names whole, at a phone\'s '
      'width and wider, at one height: X by its mark alone, the others 5 px '
      'from theirs, all marks from 330 wide, or none', (tester) async {
    for (final touch in [false, true]) {
      for (var width = 300.0; width <= 700; width += 2) {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.light(),
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: PostNetworkChoice(
                  chosen: PostNetwork.instagram,
                  touch: touch,
                  onPick: (_) {},
                ),
              ),
            ),
          ),
        );
        final heights = <double>{};
        final marked = {
          for (final network in PostNetwork.values.where(PostMark.has))
            find
                .byKey(ValueKey('post-mark-${network.wire}'))
                .evaluate()
                .isNotEmpty,
        };
        expect(marked, hasLength(1), reason: 'all marks or none, at $width');
        if (width >= 330) {
          expect(marked.single, isTrue, reason: 'marks at $width');
        }
        for (final network in PostNetwork.values) {
          final label = find.byKey(
            ValueKey('post-network-label-${network.wire}'),
          );
          final mark = find.byKey(ValueKey('post-mark-${network.wire}'));
          if (network == PostNetwork.x) {
            expect(
              label.evaluate().length + mark.evaluate().length,
              1,
              reason: "X's mark is its letter: mark or name, at $width",
            );
          }
          if (label.evaluate().isNotEmpty) {
            expect(
              tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
              isFalse,
              reason: '${network.label} at $width, touch: $touch',
            );
            if (mark.evaluate().isNotEmpty) {
              expect(
                tester.getRect(label).left - tester.getRect(mark).right,
                moreOrLessEquals(PostNetworkChoice.markGap),
                reason: '${network.label} at $width',
              );
            }
          }
          if (width >= 400) {
            expect(
              mark,
              PostMark.has(network) ? findsOneWidget : findsNothing,
              reason: 'the marks stand where there is room, at $width',
            );
          }
          heights.add(
            tester
                .getSize(find.byKey(ValueKey('post-network-${network.wire}')))
                .height,
          );
        }
        expect(heights, hasLength(1), reason: 'at $width');
      }
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('a post, ${brightness.name}', (tester) async {
      tester.view
        ..physicalSize = const Size(420, 360)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          home: Builder(
            builder: (context) => ColoredBox(
              color: context.palette.surfaceBackground,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  key: const ValueKey('post-golden'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        MakePostChip(onPressed: null, credit: true),
                        MakePostChip(onPressed: null, credit: false),
                        MakePostChip(
                          onPressed: null,
                          credit: true,
                          touch: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    PostNetworkChoice(
                      chosen: PostNetwork.linkedin,
                      written: const {PostNetwork.linkedin, PostNetwork.x},
                      onPick: (_) {},
                    ),
                    const SizedBox(height: 14),
                    KapyPostText(
                      'Ran 5k after work, first run in a while. We raised a '
                      'big funding round from investors.',
                      note: day,
                      style: kapyText(15, 22, context.palette.textPrimary),
                    ),
                    const SizedBox(height: 14),
                    AnotherPostRow(
                      label: 'the export fix',
                      credit: true,
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await loadPostMarks(tester, find.byKey(const ValueKey('post-golden')));
      await expectLater(
        find.byType(ColoredBox).first,
        matchesGoldenFile('goldens/kapy_ai_post_${brightness.name}.png'),
      );
    });
  }
}
