import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_chart.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_code.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_diagram.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_markdown.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

/// What Kapy AI draws in an answer from its numbers, its arrows and its
/// code: charts, diagrams and code in colour.

const _bars = '''
:::chart bar Where the Lisbon money goes
| Item | Cost |
|---|---|
| Hotel | €896 |
| Flights | €412 |
| Food, planned | €280 |
| Trains, planned | €32 |
:::''';

const _line = '''
:::chart line Spending by month
| Month | Spent (₹) |
|---|---|
| Aug | 41,200 |
| Sep | 38,900 |
| Oct | 52,300 |
| Nov | 47,800 |
:::''';

const _pie = '''
:::chart pie Where it went
| What | Share |
|---|---|
| Rent | 60% |
| Food | 25% |
| Travel | 15% |
:::''';

const _chain = '''
:::diagram
Rossio: 9:11 AM
Rossio -> Sintra: 9:50 AM
Sintra -> Pena Palace: from 10:15 AM
Pena Palace -> Moorish Castle: walk down
Moorish Castle -> Quinta da Regaleira: bus 434
:::''';

const _branches = '''
:::diagram
Idea -> Draft: write
Idea -> Sketch: draw
Draft -> Review
Sketch -> Review
Review -> Post
:::''';

const _python = '''
```python
costs = {"flights": 412, "hotel": 896}
each = sum(costs.values()) / 2
print(f"Ana and I each pay {each:.0f} €")
```''';

final _pythonCode = _python.split('\n').sublist(1, 4).join('\n');

Widget _app(
  String text, {
  Brightness brightness = Brightness.light,
  double width = 560,
  bool streaming = false,
}) => MaterialApp(
  theme: brightness == Brightness.dark ? KapyTheme.dark() : KapyTheme.light(),
  debugShowCheckedModeBanner: false,
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        child: SelectionArea(
          child: SingleChildScrollView(
            child: KapyAiMarkdown(text, sources: text, streaming: streaming),
          ),
        ),
      ),
    ),
  ),
);

Iterable<Key> _keys(WidgetTester tester, String prefix) => tester.allWidgets
    .map((widget) => widget.key)
    .whereType<ValueKey<String>>()
    .where((key) => key.value.startsWith(prefix));

RichText _richText(WidgetTester tester, String words) =>
    tester.widget<RichText>(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == words,
      ),
    );

void main() {
  setUpAll(loadTestFonts);

  group('charts', () {
    testWidgets('bars: each label, its number as written, its bar, the '
        'largest darker', (tester) async {
      await tester.pumpWidget(_app(_bars));
      expect(find.byKey(const ValueKey('kapy-ai-chart-bar')), findsOneWidget);
      expect(find.text('Where the Lisbon money goes'), findsOneWidget);
      for (final (label, amount) in [
        ('Hotel', '€896'),
        ('Flights', '€412'),
        ('Food, planned', '€280'),
        ('Trains, planned', '€32'),
      ]) {
        expect(find.text(label), findsOneWidget);
        expect(find.text(amount), findsOneWidget);
      }
      final palette = tester.element(find.text('Hotel')).palette;
      final bar = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('kapy-ai-chart-bar-'),
      );
      expect(bar, findsNWidgets(4));
      Color colour(int i) =>
          (tester
                      .widget<Container>(
                        find.byKey(ValueKey('kapy-ai-chart-bar-$i')),
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      double width(int i) =>
          tester.getSize(find.byKey(ValueKey('kapy-ai-chart-bar-$i'))).width;
      expect(colour(0), palette.textTertiary);
      for (final i in [1, 2, 3]) {
        expect(colour(i), _soft(palette));
      }
      expect(width(1) / width(0), closeTo(412 / 896, 0.01));
      expect(width(0), lessThanOrEqualTo(360));
      // Each number just after its own bar.
      expect(
        tester.getRect(find.text('€412')).left,
        greaterThan(
          tester
              .getRect(find.byKey(const ValueKey('kapy-ai-chart-bar-1')))
              .right,
        ),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('kapy-ai-chart-bar'))),
        matchesSemantics(
          label:
              'Where the Lisbon money goes. Hotel, €896. Flights, €412. '
              'Food, planned, €280. Trains, planned, €32',
        ),
      );
    });

    testWidgets('a line: a label under each point, and the currency its '
        'header shows', (tester) async {
      await tester.pumpWidget(_app(_line));
      expect(
        find.byKey(const ValueKey('kapy-ai-chart-line-plot')),
        findsOneWidget,
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('kapy-ai-chart-line-plot')))
            .height,
        KapyAiChart.linePlotHeight,
      );
      expect(KapyAiChart.linePlotHeight, lessThanOrEqualTo(96));
      for (final month in ['Aug', 'Sep', 'Oct', 'Nov']) {
        expect(find.text(month), findsOneWidget);
      }
      for (final amount in ['₹41,200', '₹38,900', '₹52,300', '₹47,800']) {
        expect(find.text(amount), findsOneWidget);
      }
      // Each number over its own label, the higher higher.
      expect(
        tester.getCenter(find.text('₹52,300')).dx,
        closeTo(tester.getCenter(find.text('Oct')).dx, 1),
      );
      expect(
        tester.getCenter(find.text('₹52,300')).dy,
        lessThan(tester.getCenter(find.text('₹38,900')).dy),
      );
    });

    testWidgets('a pie: each label with its share, the largest darkest', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_pie));
      expect(
        find.byKey(const ValueKey('kapy-ai-chart-pie-ring')),
        findsOneWidget,
      );
      for (final (label, share) in [
        ('Rent', '60%'),
        ('Food', '25%'),
        ('Travel', '15%'),
      ]) {
        expect(find.text(label), findsOneWidget);
        expect(find.text(share), findsOneWidget);
      }
      final palette = tester.element(find.text('Rent')).palette;
      Color swatch(int i) =>
          (tester
                      .widget<Container>(
                        find.byKey(ValueKey('kapy-ai-chart-slice-$i')),
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      expect(swatch(0), palette.textTertiary);
      expect(swatch(2), _soft(palette));
    });

    testWidgets('a pie of plain numbers shows each share as a percent', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(':::chart pie Split\n| Ana | 300 |\n| Me | 100 |\n:::'),
      );
      expect(find.text('300'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
    });

    testWidgets('while it is written it is a frame that keeps its height', (
      tester,
    ) async {
      final heights = <double>[];
      final lines = _bars.split('\n');
      for (var end = 1; end < lines.length - 1; end++) {
        await tester.pumpWidget(
          _app('${lines.take(end + 1).join('\n')}\n', streaming: true),
        );
        expect(
          find.byKey(const ValueKey('kapy-ai-chart-open')),
          findsOneWidget,
        );
        expect(find.text('Hotel'), findsNothing);
        heights.add(tester.getSize(find.byType(KapyAiChart)).height);
      }
      expect(heights, hasLength(greaterThan(4)));
      expect(heights.toSet(), hasLength(1));
      // A title on the line after the marker takes the room kept for it.
      await tester.pumpWidget(_app(':::chart bar\n', streaming: true));
      final before = tester.getSize(find.byType(KapyAiChart)).height;
      await tester.pumpWidget(
        _app(':::chart bar\nMoney\n| Hotel | 896 |\n', streaming: true),
      );
      expect(find.text('Money'), findsOneWidget);
      expect(tester.getSize(find.byType(KapyAiChart)).height, before);
      await tester.pumpWidget(_app(_bars));
      expect(find.text('Hotel'), findsOneWidget);
    });

    testWidgets('in light and dark the lighter bars and slices stand at 3:1 '
        'or more from the grounds an answer sits on', (tester) async {
      for (final (text, brightness) in [
        for (final brightness in Brightness.values) ...[
          (_bars, brightness),
          (_pie, brightness),
        ],
      ]) {
        await tester.pumpWidget(_app(text, brightness: brightness));
        final palette = tester.element(find.byType(KapyAiChart)).palette;
        final marks = [
          for (final key in _keys(tester, 'kapy-ai-chart-'))
            if (RegExp(
              r'-(bar|slice)-\d+$',
            ).hasMatch((key as ValueKey<String>).value))
              (tester.widget<Container>(find.byKey(key)).decoration!
                      as BoxDecoration)
                  .color!,
        ];
        expect(marks, hasLength(greaterThan(2)));
        for (final mark in marks) {
          for (final ground in [
            palette.sidebarBackground,
            palette.editorBackground,
            palette.cardBackground,
          ]) {
            expect(contrastOf(mark, ground), greaterThanOrEqualTo(3));
          }
          expect(mark.r, closeTo(mark.g, 0.001), reason: 'grey, never orange');
          expect(mark.g, closeTo(mark.b, 0.001));
        }
        // The largest still the strongest.
        expect(marks.first, palette.textTertiary);
        expect(marks.skip(1).toSet().contains(palette.textTertiary), isFalse);
      }
    });

    testWidgets('one that is not numbers is its table', (tester) async {
      await tester.pumpWidget(
        _app(
          ':::chart line Flats\n| Flat | Rent |\n|---|---|\n'
          '| HSR | about 38k |\n| Indiranagar | ask |\n:::',
        ),
      );
      expect(find.byType(KapyAiChart), findsNothing);
      expect(find.byType(Table), findsOneWidget);
      expect(find.text('about 38k'), findsOneWidget);
    });

    testWidgets('its words can be selected', (tester) async {
      await tester.pumpWidget(_app(_bars));
      expect(_richText(tester, 'Hotel').selectionRegistrar, isNotNull);
      expect(_richText(tester, '€896').selectionRegistrar, isNotNull);
    });
  });

  group('diagrams', () {
    testWidgets('two drawings in a row stand apart, so they never read as '
        'one', (tester) async {
      await tester.pumpWidget(_app('$_chain\n$_branches'));
      final diagrams = find.byType(KapyAiDiagram);
      expect(diagrams, findsNWidgets(2));
      final gap =
          tester.getRect(diagrams.at(1)).top -
          tester.getRect(diagrams.at(0)).bottom;
      expect(gap, greaterThanOrEqualTo(24));
    });

    testWidgets('steps in order run across, the words on each arrow under '
        'the step it reaches', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(_chain, width: 1400));
      expect(
        find.byKey(const ValueKey('kapy-ai-diagram-chain')),
        findsOneWidget,
      );
      final rossio = tester.getRect(find.text('Rossio'));
      final sintra = tester.getRect(find.text('Sintra'));
      final quinta = tester.getRect(find.text('Quinta da Regaleira'));
      expect(sintra.left, greaterThan(rossio.right));
      expect(quinta.left, greaterThan(sintra.right));
      double middle(int box) =>
          tester.getCenter(find.byKey(ValueKey('kapy-ai-diagram-box-$box'))).dy;
      expect(middle(0), middle(1));
      expect(middle(4), middle(0));
      final first = tester.getRect(find.text('9:11 AM'));
      expect(first.top, greaterThanOrEqualTo(rossio.bottom));
      expect(first.center.dx, closeTo(rossio.center.dx, 1));
      final note = tester.getRect(find.text('9:50 AM'));
      expect(note.top, greaterThanOrEqualTo(sintra.bottom));
      expect(note.center.dx, closeTo(sintra.center.dx, 1));
      expect(find.text('walk down'), findsOneWidget);
      expect(
        tester.getSemantics(find.byType(KapyAiDiagram)),
        matchesSemantics(
          label:
              'Rossio, 9:11 AM, then Sintra, 9:50 AM, then Pena Palace, '
              'from 10:15 AM, then Moorish Castle, walk down, then Quinta da '
              'Regaleira, bus 434',
        ),
      );
    });

    testWidgets('steps wrap onto the next row when the answer is narrow', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_chain, width: 320));
      final first = tester.getRect(find.text('Rossio'));
      final last = tester.getRect(find.text('Quinta da Regaleira'));
      expect(last.top, greaterThan(first.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('anything else lays out top to bottom in layers', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_branches));
      expect(
        find.byKey(const ValueKey('kapy-ai-diagram-layers')),
        findsOneWidget,
      );
      double y(String name) => tester.getCenter(find.text(name)).dy;
      expect(y('Draft'), greaterThan(y('Idea')));
      expect(y('Sketch'), y('Draft'));
      expect(y('Review'), greaterThan(y('Draft')));
      expect(y('Post'), greaterThan(y('Review')));
      expect(
        tester.getCenter(find.text('Draft')).dx,
        lessThan(tester.getCenter(find.text('Sketch')).dx),
      );
      expect(find.text('write'), findsOneWidget);
      expect(find.text('draw'), findsOneWidget);
    });

    testWidgets('a branching diagram reads each arrow, then each step\'s own '
        'words', (tester) async {
      await tester.pumpWidget(
        _app(
          ':::diagram\nIdea: Monday\nIdea -> Draft: write\nIdea -> Sketch\n:::',
        ),
      );
      expect(find.text('Monday'), findsOneWidget);
      expect(
        tester.getSemantics(find.byType(KapyAiDiagram)),
        matchesSemantics(
          label: 'Idea to Draft, write. Idea to Sketch. Idea, Monday',
        ),
      );
    });

    testWidgets('a step with its own words and words on the arrow into it '
        'shows both, its own first', (tester) async {
      await tester.pumpWidget(
        _app(':::diagram\nA -> B: by train\nB: 9:50 AM\n:::'),
      );
      expect(find.text('9:50 AM\nby train'), findsOneWidget);
    });

    testWidgets('a box several arrows with different words reach lists each '
        'by where it comes from', (tester) async {
      await tester.pumpWidget(
        _app(':::diagram\nAna -> Pay: rent\nMe -> Pay: food\n:::'),
      );
      expect(find.text('Ana: rent\nMe: food'), findsOneWidget);
    });

    testWidgets('a loop still draws, each box once', (tester) async {
      await tester.pumpWidget(
        _app(':::diagram\nAsk -> Answer\nAnswer -> Ask: again\n:::'),
      );
      expect(find.text('Ask'), findsOneWidget);
      expect(find.text('Answer'), findsOneWidget);
      expect(find.text('again'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('draws at most 24 arrows', (tester) async {
      final links = [for (var i = 0; i < 30; i++) 'S$i -> S${i + 1}'];
      await tester.pumpWidget(
        _app(':::diagram\n${links.join('\n')}\n:::', width: 900),
      );
      expect(_keys(tester, 'kapy-ai-diagram-box-'), hasLength(25));
      expect(find.text('S24'), findsOneWidget);
      expect(find.text('S25'), findsNothing);
      expect(
        DiagramShape.of([
          for (var i = 0; i < 30; i++) AnswerLink('A$i', 'B$i'),
        ]).edges,
        hasLength(24),
      );
    });

    testWidgets('while it is written it is a frame that keeps its height', (
      tester,
    ) async {
      final lines = _chain.split('\n');
      final heights = <double>[];
      for (var end = 1; end < lines.length - 1; end++) {
        await tester.pumpWidget(
          _app('${lines.take(end + 1).join('\n')}\n', streaming: true),
        );
        expect(
          find.byKey(const ValueKey('kapy-ai-diagram-open')),
          findsOneWidget,
        );
        heights.add(tester.getSize(find.byType(KapyAiDiagram)).height);
      }
      expect(heights, hasLength(greaterThan(2)));
      expect(heights.toSet(), hasLength(1));
    });

    testWidgets('its words can be selected', (tester) async {
      await tester.pumpWidget(_app(_branches));
      expect(_richText(tester, 'Review').selectionRegistrar, isNotNull);
      expect(_richText(tester, 'write').selectionRegistrar, isNotNull);
    });
  });

  group('code', () {
    /// The code as its block draws it, under the text's own default style.
    TextSpan code(WidgetTester tester) =>
        (tester
                        .widget<RichText>(
                          find.descendant(
                            of: find.byKey(const ValueKey('kapy-ai-code-text')),
                            matching: find.byType(RichText),
                          ),
                        )
                        .text
                    as TextSpan)
                .children!
                .single
            as TextSpan;

    Color? colourOf(TextSpan root, String words) {
      Color? found;
      root.visitChildren((span) {
        if (span is TextSpan && span.text == words) {
          found = span.style?.color;
          return false;
        }
        return true;
      });
      return found;
    }

    testWidgets('a language the editor knows is in its colours, under its '
        'name', (tester) async {
      await tester.pumpWidget(_app(_python));
      expect(find.text('Python'), findsOneWidget);
      final palette = tester.element(find.text('Python')).palette;
      final root = code(tester);
      expect(root.toPlainText(), _pythonCode);
      expect(colourOf(root, '"flights"'), palette.codeString);
      expect(colourOf(root, '412'), palette.codeNumber);
      expect(colourOf(root, 'sum'), palette.codeBuiltIn);
      expect(root.children, hasLength(greaterThan(5)));
    });

    testWidgets('an alias reads as its language', (tester) async {
      await tester.pumpWidget(_app('```js\nconst a = 1;\n```'));
      expect(find.text('JavaScript'), findsOneWidget);
      expect(code(tester).children, hasLength(greaterThan(1)));
    });

    testWidgets('a language it does not know stays plain, with no name over '
        'it', (tester) async {
      await tester.pumpWidget(_app('```elixir\nIO.puts("hi")\n```'));
      expect(find.text('elixir'), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('kapy-ai-code-language')))
            .data,
        '',
      );
      final root = code(tester);
      expect(root.children, hasLength(1));
      expect((root.children!.single as TextSpan).style, isNull);
      expect(root.toPlainText(), 'IO.puts("hi")');
    });

    test('each language under the name a person knows it by', () {
      expect(kapyAiLanguageName('cpp'), 'C++');
      expect(kapyAiLanguageName('csharp'), 'C#');
      expect(kapyAiLanguageName('cs'), 'C#');
      expect(kapyAiLanguageName('objectivec'), 'Objective-C');
      expect(kapyAiLanguageName('objc'), 'Objective-C');
      for (final shell in ['sh', 'bash', 'zsh', 'shell', 'Bash']) {
        expect(kapyAiLanguageName(shell), 'Shell', reason: shell);
      }
      for (final none in ['plaintext', 'text', 'txt', 'elixir', '']) {
        expect(kapyAiLanguageName(none), isNull, reason: none);
      }
      expect(kapyAiLanguageName('py'), 'Python');
      expect(kapyAiLanguageName('ts'), 'TypeScript');
    });

    testWidgets('a shell block is called Shell', (tester) async {
      await tester.pumpWidget(_app('```zsh\nls -la\n```'));
      expect(find.text('Shell'), findsOneWidget);
    });

    for (final brightness in Brightness.values) {
      testWidgets('plain code is drawn at the weight of the answer on a Mac, '
          '${brightness.name}', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await tester.pumpWidget(_app(_python, brightness: brightness));
        final weight = code(
          tester,
        ).style!.fontVariations!.singleWhere((v) => v.axis == 'wght').value;
        expect(weight, AppWeight.drawn(400, brightness: brightness));
        expect(weight, lessThan(400));
      });
    }

    testWidgets('no language is plain, with Copy still there', (tester) async {
      await tester.pumpWidget(_app('```\nnpm test\n```'));
      expect(code(tester).children, hasLength(1));
      expect(find.byKey(const ValueKey('kapy-ai-code-copy')), findsOneWidget);
    });

    testWidgets('Copy copies the code as it was written', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(_app(_python));
      expect(find.text('Copy'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-code-copy')));
      await tester.pump();
      expect(copied, _pythonCode);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('while it is written there is no Copy, and the row over it '
        'keeps its height', (tester) async {
      await tester.pumpWidget(_app('```python\nprint(1)\n', streaming: true));
      expect(find.byKey(const ValueKey('kapy-ai-code-copy')), findsNothing);
      final open = tester.getSize(find.byType(KapyAiCode)).height;
      await tester.pumpWidget(_app('```python\nprint(1)\n```'));
      expect(find.byKey(const ValueKey('kapy-ai-code-copy')), findsOneWidget);
      expect(tester.getSize(find.byType(KapyAiCode)).height, open);
    });

    testWidgets('a long line scrolls sideways and stays selectable', (
      tester,
    ) async {
      final long = 'ls -la ~/Documents/Trips/Lisbon ' * 6;
      await tester.pumpWidget(_app('```sh\n$long\n```', width: 360));
      final scroll = find.byKey(const ValueKey('kapy-ai-code'));
      expect(
        tester.widget<SingleChildScrollView>(scroll).scrollDirection,
        Axis.horizontal,
      );
      expect(tester.takeException(), isNull);
      final text = tester.widget<RichText>(
        find.descendant(
          of: find.byKey(const ValueKey('kapy-ai-code-text')),
          matching: find.byType(RichText),
        ),
      );
      expect(text.selectionRegistrar, isNotNull);
    });
  });

  group('pictures', () {
    final frame = GlobalKey();

    Future<void> shoot(
      WidgetTester tester,
      String name,
      String text,
      Brightness brightness,
    ) async {
      tester.view.physicalSize = const Size(600, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => Container(
                  key: frame,
                  width: 560,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: context.palette.sidebarBackground,
                    border: Border.all(color: context.palette.separator),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SingleChildScrollView(
                    child: KapyAiMarkdown(text, sources: text),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await expectLater(
        find.byKey(frame),
        matchesGoldenFile(
          'goldens/kapy_ai_draw_${name}_${brightness.name}.png',
        ),
      );
    }

    for (final brightness in Brightness.values) {
      testWidgets('charts, ${brightness.name}', (tester) async {
        await shoot(tester, 'charts', '$_bars\n\n$_line\n\n$_pie', brightness);
      });
      testWidgets('diagrams, ${brightness.name}', (tester) async {
        await shoot(tester, 'diagrams', '$_chain\n\n$_branches', brightness);
      });
      testWidgets('code, ${brightness.name}', (tester) async {
        await shoot(tester, 'code', _python, brightness);
      });
    }
  });
}

/// The lighter bars' and slices' grey: the divider ink, moved toward the
/// largest's only as far as 3:1 from every ground an answer sits on.
Color _soft(CalcPalette palette) => standingOut(
  palette.textDivider,
  toward: palette.textTertiary,
  on: [
    palette.sidebarBackground,
    palette.editorBackground,
    palette.cardBackground,
  ],
);
