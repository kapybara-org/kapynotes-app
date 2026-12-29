import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/count_price.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/calc/keyword_help.dart';
import 'package:kapy_notes/calc/parser.dart';
import 'package:kapy_notes/calc/phrases.dart';

void main() {
  test('every colored calculator keyword has an explanation', () {
    expect(calcKeywordHelp.keys.toSet(), {
      ...calcKeywords,
      ...Phrases.words,
      ...countTimesWords,
    });
  });

  test('colours nothing in a comment, after # or //', () {
    const body = '2 + 2 // rough estimate\n3 * 4 #check this 100 km';
    final coloured = Highlighter(
      CalcEngine().registry,
    ).spans(body).map((span) => body.substring(span.start, span.end)).toList();

    expect(coloured, ['2', '+', '2', '3', '*', '4']);
  });

  test("a web address's slashes never cut the sum after it short", () {
    const body = 'https://example.com/path//part 2 + 3 // real comment';
    final coloured = Highlighter(
      CalcEngine().registry,
    ).spans(body).map((span) => body.substring(span.start, span.end)).toList();

    expect(coloured, ['2', '+', '3']);
  });

  test('keeps numbers in an explicit description plain', () {
    const body = '7KvA Solar System : 12000rs';
    final numberText =
        Highlighter(CalcEngine(ratesPerUsd: const {'INR': 80}).registry)
            .spans(body)
            .where((span) => span.kind == HighlightKind.number)
            .map((span) => body.substring(span.start, span.end))
            .toList();

    expect(numberText, ['12000']);
  });

  test('highlights bracketless functions and temporal names', () {
    const body = 'sqrt 16\ntoday + 2 weeks';
    final highlighted = Highlighter(CalcEngine().registry)
        .spans(body)
        .map((span) => (body.substring(span.start, span.end), span.kind))
        .toList();

    expect(highlighted, contains(('sqrt', HighlightKind.function)));
    expect(highlighted, contains(('today', HighlightKind.constant)));
  });

  test('colours ×, ÷ and − as operators and leaves dashes as text', () {
    final highlighter = Highlighter(
      CalcEngine(ratesPerUsd: const {'EUR': 0.5}).registry,
    );
    List<(String, HighlightKind)> spans(String body) => highlighter
        .spans(body)
        .map((span) => (body.substring(span.start, span.end), span.kind))
        .toList();

    expect(spans('3 × 49 usd'), contains(('×', HighlightKind.operator)));
    expect(spans('10 ÷ 4'), contains(('÷', HighlightKind.operator)));
    expect(spans('10 − 3'), contains(('−', HighlightKind.operator)));
    expect(spans('Lunch — 12 usd'), [
      ('12', HighlightKind.number),
      ('usd', HighlightKind.currency),
    ]);
    expect(spans('2020–2024'), [('2020', HighlightKind.number)]);
  });

  test('leaves a constant alone on a line uncolored, as prose', () {
    final highlighter = Highlighter(CalcEngine().registry);
    expect(highlighter.spans('e'), isEmpty);
    expect(highlighter.spans('pi'), isEmpty);
    final kinds = highlighter.spans('2 * pi').map((span) => span.kind).toList();
    expect(kinds, contains(HighlightKind.constant));
  });
}
