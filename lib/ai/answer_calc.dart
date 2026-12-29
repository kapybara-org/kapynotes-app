import '../calc/engine.dart';
import 'answer_markdown.dart';

/// What the note's own calculator shows for [calc], as a note of the same
/// lines with `total` under them shows it: each line's result by its index
/// in [AnswerCalc.lines], for the lines with an amount it can read, and the
/// total, or null when it can't add them up. The model never writes the
/// total.
({Map<int, LineResult> lines, LineResult? total}) answerCalcResults(
  AnswerCalc calc,
  CalcEngine engine,
) {
  final at = <int>[];
  final lines = <String>[];
  for (final (i, line) in calc.lines.indexed) {
    if (line.amount case final amount?) {
      at.add(i);
      lines.add('${plainInline(line.label)}: $amount');
    }
  }
  if (lines.isEmpty) return (lines: const {}, total: null);
  final results = engine.evaluateDocument([...lines, 'total'].join('\n'));
  final total = results[lines.length];
  return (
    lines: {for (final (row, i) in at.indexed) i: ?results[row]},
    total: total != null && total.isTotal ? total : null,
  );
}

/// [calc]'s total as [answerCalcResults] works it out, as text, or null.
String? answerCalcTotal(AnswerCalc calc, CalcEngine engine) =>
    answerCalcResults(calc, engine).total?.text;
