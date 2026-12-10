import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../calc/engine.dart';
import '../core/editor_font.dart';
import '../core/system_region.dart';
import '../data/note.dart';
import 'note_pdf.dart';
import 'note_print.dart';
import 'print_fonts.dart';

/// Opens the system's own print window with [note] laid out on paper.
///
/// The window lays the note out again for whatever paper and orientation
/// are picked there, and it is where Save as PDF lives on every platform.
/// It starts on Letter where Letter is the norm and on A4 everywhere else.
/// Returns false when there's no printing on this device.
Future<bool> printNote(
  Note note, {
  required bool markdown,
  required bool showResults,
  required bool calculationsHidden,
  required CalcEngine engine,
  required WritingFont writingFont,
  required PrintImageBytes imageBytes,
  DateTime? day,
}) async {
  if (_printing) return true;
  _printing = true;
  try {
    final info = await Printing.info();
    if (!info.canPrint) return false;
    final print = await NotePrint.readAway(
      note,
      markdown: markdown,
      showResults: showResults,
      calculationsHidden: calculationsHidden,
      engine: engine,
      day: day,
    );
    final fonts = await PrintFonts.load();
    await Printing.layoutPdf(
      name: print.titleText.isEmpty ? Note.untitled : print.titleText,
      format: paperFor(await SystemRegion.read()),
      onLayout: (format) => buildNotePdf(
        print,
        format: format,
        writingFont: writingFont,
        fonts: fonts,
        imageBytes: imageBytes,
      ),
    );
    return true;
  } finally {
    _printing = false;
  }
}

/// One print window at a time: a second Cmd+P while one opens does nothing.
bool _printing = false;

/// Letter in the United States, Canada and the parts of Latin America and
/// Asia that use it; A4 everywhere else, and where the region is unknown.
PdfPageFormat paperFor(String? region) =>
    _letterRegions.contains(region) ? PdfPageFormat.letter : PdfPageFormat.a4;

const _letterRegions = {
  'US', 'CA', 'MX', 'PR', 'GT', 'SV', 'HN', 'NI', 'CR', 'PA', //
  'CO', 'VE', 'CL', 'DO', 'PH',
};
