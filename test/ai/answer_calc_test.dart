import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_calc.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/calc/engine.dart';

void main() {
  final engine = CalcEngine();

  AnswerCalc sum(String body) =>
      answerBlocks(':::calc\n$body\n:::').whereType<AnswerCalc>().single;

  group('a sum in an answer, worked out as a note works it out', () {
    test(
      "each counted line has its result, and the total comes under them",
      () {
        final calc = sum(
          'Flights: 412\nHotel: 3 × 299\nTaxis\nTrains: 32\nTotal',
        );
        final results = answerCalcResults(calc, engine);
        expect(results.total?.text, '1,341');
        expect(results.total?.isTotal, isTrue);
        expect(results.lines.keys, [0, 1, 3]);
        expect(results.lines[1]?.text, '897');
        expect(results.lines[1]?.shows, isTrue);
        expect(results.lines[0]?.text, '412');
        expect(answerCalcTotal(calc, engine), '1,341');
      },
    );

    test("the model's own total is never read", () {
      final calc = sum('Flights: 412\nHotel: 588\nTotal: 9,999');
      expect(answerCalcResults(calc, engine).total?.text, '1,000');
    });

    test('lines it cannot add up give no total, and words alone give none', () {
      expect(answerCalcResults(sum('Taxis\nTotal'), engine).total, isNull);
      expect(answerCalcResults(sum('Taxis\nTotal'), engine).lines, isEmpty);
      expect(answerCalcTotal(sum('Flights: soon\nTotal'), engine), isNull);
    });
  });
}
