import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_post.dart';
import 'package:material_ui/material_ui.dart';

/// The networks' own marks (KAP-1079): the files their owners publish,
/// unchanged, listed for the bundle, and drawn untinted.
void main() {
  final pubspec = File('pubspec.yaml').readAsStringSync();

  test('every mark is a file the owner published, in the bundle', () {
    final sources = File('assets/posts/SOURCES.md').readAsStringSync();
    for (final network in PostNetwork.values.where(PostMark.has)) {
      for (final dark in [false, true]) {
        final path = PostMark.asset(network, dark: dark)!;
        expect(File(path).existsSync(), isTrue, reason: path);
        expect(pubspec, contains('    - $path\n'), reason: path);
        expect(sources, contains(path.split('/').last), reason: path);
      }
    }
  });

  test('LinkedIn has no mark, only its name: it gives its mark to '
      'registered developers alone', () {
    expect(PostMark.has(PostNetwork.linkedin), isFalse);
    for (final dark in [false, true]) {
      expect(PostMark.asset(PostNetwork.linkedin, dark: dark), isNull);
    }
    expect(pubspec, isNot(contains('assets/posts/linkedin')));
    expect(
      Directory('assets/posts').listSync().map((file) => file.path),
      everyElement(isNot(contains('linkedin'))),
    );
  });

  test("a mark's own stylesheet fill goes on its shapes, and nothing else "
      'changes', () {
    for (final name in ['instagram_white', 'threads_white']) {
      final svg = File('assets/posts/$name.svg').readAsStringSync();
      final drawn = withClassFills(svg);
      expect(drawn, contains('fill="#fff"'), reason: name);
      expect(
        drawn.replaceAll(' fill="#fff"', ''),
        svg,
        reason: '$name: only the fill is added',
      );
    }
    for (final name in ['instagram_black', 'threads_black', 'x_white']) {
      final svg = File('assets/posts/$name.svg').readAsStringSync();
      expect(withClassFills(svg), svg, reason: name);
    }
    expect(
      withClassFills(
        '<style>.a{fill:#0a66c2;}.b{stroke:red}</style>'
        '<path class="a"/><path class="b"/><path class="c"/>',
      ),
      '<style>.a{fill:#0a66c2;}.b{stroke:red}</style>'
      '<path class="a" fill="#0a66c2"/><path class="b"/><path class="c"/>',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('each mark is drawn as published, never tinted, '
        '${brightness.name}', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          home: Row(
            children: [
              for (final network in PostNetwork.values.where(PostMark.has))
                PostMark(network),
            ],
          ),
        ),
      );
      for (final svg in tester.widgetList<SvgPicture>(
        find.byType(SvgPicture),
      )) {
        expect(svg.colorFilter, isNull);
      }
      for (final image in tester.widgetList<Image>(find.byType(Image))) {
        expect(image.color, isNull);
        expect((image.image as AssetImage).assetName, endsWith('.png'));
      }
      expect(
        find.byType(SvgPicture).evaluate().length +
            find.byType(Image).evaluate().length,
        PostNetwork.values.where(PostMark.has).length,
      );
    });
  }

  test('Make a post says its cost only when asked to', () {
    expect(makePostLabel(credit: true), 'Make a post · 1 credit');
    expect(makePostLabel(credit: false), 'Make a post');
  });

  testWidgets('the line under the way out never splits Kapy Notes', (
    tester,
  ) async {
    for (final network in PostNetwork.values) {
      final line = postOpenLine(network);
      if (line == null) continue;
      final name = line.indexOf('Kapy');
      final painter = TextPainter(
        text: TextSpan(
          text: line,
          style: const TextStyle(fontSize: 12, height: 16 / 12),
        ),
        textDirection: TextDirection.ltr,
      );
      addTearDown(painter.dispose);
      for (var width = 120.0; width <= 600; width += 2) {
        painter.layout(maxWidth: width);
        final tops = painter
            .getBoxesForSelection(
              TextSelection(baseOffset: name, extentOffset: name + 10),
            )
            .map((box) => box.top)
            .toSet();
        expect(tops, hasLength(1), reason: '${network.label} at $width');
      }
    }
  });

  testWidgets('the mark wraps with the last word of its sentence, never '
      'alone at the start of the next line', (tester) async {
    const note = 'Ran 5k after work, first run in a while.';
    const post =
        'Ran 5k after work, first run in a while. It felt good to be out.';
    for (var width = 280.0; width <= 600; width += 2) {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: KapyPostText(
                post,
                note: note,
                style: const TextStyle(fontSize: 14, height: 1.4),
              ),
            ),
          ),
        ),
      );
      final text = tester.getRect(find.byKey(const ValueKey('post-text')));
      final mark = tester.getRect(
        find.byKey(const ValueKey('post-not-in-note')),
      );
      expect(
        mark.left - text.left,
        greaterThan(6 + 1),
        reason: 'at $width the mark starts a line on its own',
      );
    }
  });

  testWidgets('the mark of a sentence its note doesn\'t hold is never the '
      "accent's orange", (tester) async {
    for (final theme in [KapyTheme.light(), KapyTheme.dark()]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) {
              final palette = context.palette;
              expect(notInNoteColor(palette), isNot(palette.accent));
              expect(notInNoteColor(palette), isNot(palette.accentText));
              return const SizedBox();
            },
          ),
        ),
      );
    }
  });
}
