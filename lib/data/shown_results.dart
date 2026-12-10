import '../calc/engine.dart';
import '../ui/editor/markdown_syntax.dart';
import 'note.dart';

/// How [note] reads: its whole markdown analysis, or only its tables with
/// markdown off, as the editor reads it.
MarkdownAnalysis noteAnalysis(Note note, {required bool markdown}) {
  final whole = MarkdownAnalyzer().analyze(note.body);
  return markdown ? whole : whole.tablesOnly;
}

/// What [note] shows beside its lines, by line of its body from 0, worked
/// out as the editor does: from [analysis]'s calculator text, so a list item
/// or a line in code shows nothing. Nothing for a drawing or a note whose
/// calculations are hidden, and only the lines that show a result.
///
/// Print, Kapy AI and the tools for outside assistants all read results
/// through this, so each agrees with the note line for line.
Map<int, LineResult> shownResults(
  Note note,
  MarkdownAnalysis analysis, {
  required CalcEngine engine,
  required bool calculationsHidden,
}) {
  if (calculationsHidden || note.isDrawing) return const {};
  return {
    for (final MapEntry(key: line, value: result)
        in engine
            .evaluateDocumentWithSummary(analysis.calculatorText, titled: true)
            .results
            .entries)
      if (result.shows) line: result,
  };
}
