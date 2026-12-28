import '../calc/engine.dart';
import 'answer_markdown.dart';

/// [calc]'s total as the note's own calculator works it out, the way a note
/// of the same lines with `total` under them shows it, or null when it can't
/// read the lines as amounts it can add. The model never writes the total.
String? answerCalcTotal(AnswerCalc calc, CalcEngine engine) {
  final lines = [
    for (final line in calc.lines)
      if (line.amount case final amount?) '${plainInline(line.label)}: $amount',
  ];
  if (lines.isEmpty) return null;
  final result = engine.evaluateDocument(
    [...lines, 'total'].join('\n'),
  )[lines.length];
  return result != null && result.isTotal ? result.text : null;
}
