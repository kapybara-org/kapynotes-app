import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/editor_font.dart';
import '../core/theme.dart';
import '../data/note_drawing.dart';
import '../ui/editor/markdown_syntax.dart';
import 'note_print.dart';
import 'print_fonts.dart';

/// Fetches a picture's bytes by its hash, or null when it can't be had.
typedef PrintImageBytes = Future<Uint8List?> Function(String hash);

/// Lays [note] out on pages of [format] and returns the PDF.
///
/// Text is real text in the note's writing font, embedded, in black on
/// white whatever the app's theme. Words the font can't draw, such as Hindi
/// and other scripts whose letters join, and emoji, are drawn by the app's
/// own text engine at 600 dpi instead, and so are formulas. A page breaks
/// only between lines, table rows and pictures, never inside one, and a
/// heading moves over with the line after it.
Future<Uint8List> buildNotePdf(
  NotePrint note, {
  required PdfPageFormat format,
  required WritingFont writingFont,
  required PrintFonts fonts,
  required PrintImageBytes imageBytes,
  bool compress = true,
}) async {
  final layout = _Layout(note, format, writingFont, fonts);
  await layout.prepare(imageBytes);
  return Isolate.run(() => layout.save(compress: compress));
}

const PdfColor _ink = PdfColor.fromInt(0xFF1A1A1A);
const PdfColor _soft = PdfColor.fromInt(0xFF5E5E5E);
const PdfColor _faint = PdfColor.fromInt(0xFF8C8C8C);

/// The corner a picture, a table and a code block share.
const _corner = pw.Radius.circular(4);
const PdfColor _hairline = PdfColor.fromInt(0xFFDADADA);
const PdfColor _leader = PdfColor.fromInt(0xFFE3E3E3);
const PdfColor _wash = PdfColor.fromInt(0xFFF1F1F1);
const PdfColor _headerWash = PdfColor.fromInt(0xFFF3F3F3);
const PdfColor _quoteBar = PdfColor.fromInt(0xFFBDBDBD);

/// Pixels per point of a word or formula the app's text engine draws.
const double _rasterScale = 600 / 72;

/// Everything about how one stretch of words is set, for drawing it.
@immutable
class _Look {
  const _Look({
    required this.family,
    required this.size,
    this.bold = false,
    this.italic = false,
    this.color = _ink,
  });

  final String? family;
  final double size;
  final bool bold;
  final bool italic;
  final PdfColor color;

  _Look copyWith({
    String? family,
    double? size,
    bool? bold,
    bool? italic,
    PdfColor? color,
  }) => _Look(
    family: family ?? this.family,
    size: size ?? this.size,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    color: color ?? this.color,
  );

  @override
  bool operator ==(Object other) =>
      other is _Look &&
      other.family == family &&
      other.size == size &&
      other.bold == bold &&
      other.italic == italic &&
      other.color == color;

  @override
  int get hashCode => Object.hash(family, size, bold, italic, color);
}

/// A word or formula drawn as a picture, and where its baseline is.
class _Raster {
  const _Raster(this.image, this.width, this.height, this.descent);

  final pw.ImageProvider image;
  final double width;
  final double height;
  final double descent;
}

class _Layout {
  _Layout(this.note, this.format, this.writingFont, this.fonts);

  final NotePrint note;
  final PdfPageFormat format;
  final WritingFont writingFont;
  final PrintFonts fonts;

  static const double _mm = PdfPageFormat.mm;

  /// The writing size on paper: Clean's 15 on the page is 10.5 pt, and the
  /// other faces keep their steps from it.
  late final double size =
      10.5 *
      (WritingFont.clean.editorSize +
          writingFont.editorSize -
          WritingFont.clean.editorSize) /
      WritingFont.clean.editorSize;

  /// Room for a list marker: the page's 27 beside 15.
  late final double markerRoom = size * 27 / 15;

  late final _Look body = _Look(family: writingFont.fontFamily, size: size);

  /// Mixed sets titles and headings in the handwritten face.
  String? get _headingFamily =>
      writingFont == WritingFont.mixed ? AppFonts.hand : writingFont.fontFamily;

  late final _Look titleLook = _Look(
    family: _headingFamily,
    size: 20 * size / 10.5,
    bold: writingFont != WritingFont.pixel,
  );

  _Look _heading(int level) => body.copyWith(
    family: _headingFamily,
    size:
        size *
        (switch (level) {
          <= 1 => 22,
          2 => 19,
          3 => 17,
          _ => 15,
        }) /
        15,
    bold: true,
    color: level >= 5 ? _soft : _ink,
  );

  late final _Look codeLook = _Look(
    family: AppFonts.mono,
    size: size * 13 / 15,
  );

  final Map<String, _Raster> _rasters = {};
  final Map<String, pw.ImageProvider> _images = {};

  double get _contentWidth => format.width - 40 * _mm;

  double get _contentHeight => format.height - 18 * _mm - 22 * _mm;

  // --- Preparation: everything that has to be awaited, before layout. ---

  Future<void> prepare(PrintImageBytes imageBytes) async {
    for (final (runs, look) in _allRuns()) {
      for (final run in runs) {
        final runLook = _runLook(run, look);
        if (run.math) {
          await _rasterFormula(run.text, runLook, display: false);
          continue;
        }
        for (final (piece, drawn) in _pieces(run.text, runLook)) {
          if (!drawn) await _rasterWords(piece, runLook);
        }
      }
    }
    for (final block in note.blocks) {
      switch (block) {
        case PrintFormula(:final tex):
          await _rasterFormula(tex, body, display: true);
        case PrintImage(:final image):
          final bytes = await imageBytes(image.hash);
          if (bytes == null || bytes.isEmpty) continue;
          final provider = await _imageOf(bytes, image.mime);
          if (provider != null) _images[image.hash] = provider;
        default:
      }
    }
  }

  Iterable<(List<PrintRun>, _Look)> _allRuns() sync* {
    yield (note.title, titleLook);
    for (final block in note.blocks) {
      switch (block) {
        case PrintLine():
          yield (block.runs, _lineLook(block));
        case PrintTable(:final rows):
          for (final (index, row) in rows.indexed) {
            for (final cell in row) {
              yield (cell, _cellLook(header: index == 0));
            }
          }
        case PrintAttachment(:final words?):
          yield ([PrintRun(words)], body);
        default:
      }
    }
  }

  /// JPEG and PNG go in as they are, at their own resolution; anything else
  /// the system can open is turned into a PNG of the same size first.
  static Future<pw.ImageProvider?> _imageOf(
    Uint8List bytes,
    String mime,
  ) async {
    if (mime == 'image/jpeg' || mime == 'image/png') {
      return pw.MemoryImage(bytes);
    }
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      return png == null ? null : pw.MemoryImage(png.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// [text] cut into what the PDF font draws itself (true) and the words it
  /// can't (false), each kept whole so the text engine can join its letters.
  ///
  /// The cutting waits on the text engine, so it is done once in [prepare],
  /// where it may be, and layout only reads it back.
  List<(String, bool)> _pieces(String text, _Look look) =>
      _cut[_rasterKey(text, look)] ??= _cutInto(text, look);

  final Map<String, List<(String, bool)>> _cut = {};

  List<(String, bool)> _cutInto(String text, _Look look) {
    final face = fonts.face(look.family, bold: look.bold, italic: look.italic);
    final runes = text.runes.toList();
    final drawn = [for (final rune in runes) face.covers(rune)];
    // A word with anything the font lacks goes whole to the text engine.
    var wordStart = 0;
    for (var i = 0; i <= runes.length; i++) {
      if (i < runes.length && runes[i] != 0x20) continue;
      if (drawn.sublist(wordStart, i).contains(false)) {
        drawn.fillRange(wordStart, i, false);
      }
      wordStart = i + 1;
    }
    final pieces = <(String, bool)>[];
    var start = 0;
    for (var i = 1; i <= runes.length; i++) {
      if (i < runes.length && drawn[i] == drawn[start]) continue;
      final piece = String.fromCharCodes(runes.sublist(start, i));
      if (drawn[start]) {
        pieces.add((piece, true));
      } else {
        for (final word in _words(piece, look)) {
          pieces.add((word, false));
        }
      }
      start = i;
    }
    return pieces;
  }

  /// [text] in the words the text engine breaks it at, so a script written
  /// without spaces, as Chinese, Japanese or Thai, wraps as other words do
  /// rather than running off the page as one picture.
  List<String> _words(String text, _Look look) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _flutterStyle(look)),
      textDirection: TextDirection.ltr,
    )..layout();
    final words = <String>[];
    var start = 0;
    while (start < text.length) {
      final end = painter.getWordBoundary(TextPosition(offset: start)).end;
      final stop = end > start ? end : start + 1;
      final word = text.substring(start, stop);
      // A line never starts on a closing mark, nor ends on an opening one,
      // so those go with the word beside them.
      if (words.isNotEmpty &&
          (_closers.contains(word[0]) ||
              _openers.contains(words.last[words.last.length - 1]))) {
        words.last += word;
      } else {
        words.add(word);
      }
      start = stop;
    }
    painter.dispose();
    return words;
  }

  static const _closers =
      '、。，．・：；？！）〕］｝〉》」』】〙〗〟’”ー…‥ゝゞヽヾ々'
      'ぁぃぅぇぉっゃゅょゎァィゥェォッャュョヮヵヶ,.!?;:)]}%';
  static const _openers = '（〔［｛〈《「『【〘〖〝‘“([{';

  String _rasterKey(String text, _Look look) => '${look.hashCode}|$text';

  TextStyle _flutterStyle(_Look look) {
    final face = switch (look.family) {
      AppFonts.hand => WritingFont.handwritten,
      AppFonts.mono => WritingFont.monospace,
      AppFonts.pixel => WritingFont.pixel,
      _ => WritingFont.clean,
    };
    return TextStyle(
      fontFamily: face.fontFamily,
      fontFamilyFallback: face.fontFamilyFallback,
      fontSize: look.size,
      fontWeight: AppWeight.named(
        look.bold ? AppWeight.semibold : AppWeight.regular,
      ),
      fontVariations: face.faceVariations,
      fontStyle: look.italic ? FontStyle.italic : FontStyle.normal,
      color: Color(look.color.toInt()),
    );
  }

  Future<void> _rasterWords(String text, _Look look) async {
    final key = _rasterKey(text, look);
    if (_rasters.containsKey(key)) return;
    final painter = TextPainter(
      text: TextSpan(text: text, style: _flutterStyle(look)),
      textDirection: TextDirection.ltr,
    )..layout();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_rasterScale);
    painter.paint(canvas, Offset.zero);
    final width = painter.width;
    final height = painter.height;
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    painter.dispose();
    _rasters[key] = await _rasterOf(
      recorder.endRecording(),
      width,
      height,
      height - baseline,
    );
  }

  Future<void> _rasterFormula(
    String tex,
    _Look look, {
    required bool display,
  }) async {
    final key = _rasterKey('${display ? r'$$' : r'$'}$tex', look);
    if (_rasters.containsKey(key)) return;
    final style = _flutterStyle(look);
    _rasters[key] = await _rasterWidget(
      Math.tex(
        tex,
        mathStyle: display ? MathStyle.display : MathStyle.text,
        textStyle: style,
        onErrorFallback: (_) => Text(
          tex,
          style: _flutterStyle(codeLook.copyWith(size: look.size * 13 / 15)),
        ),
      ),
    );
  }

  static Future<_Raster> _rasterOf(
    ui.Picture picture,
    double width,
    double height,
    double descent,
  ) async {
    final image = await picture.toImage(
      math.max(1, (width * _rasterScale).ceil()),
      math.max(1, (height * _rasterScale).ceil()),
    );
    picture.dispose();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return _Raster(
      pw.MemoryImage(png!.buffer.asUint8List()),
      width,
      height,
      descent,
    );
  }

  /// Lays [child] out on its own, off screen, and draws it at 600 dpi.
  static Future<_Raster> _rasterWidget(Widget child) async {
    final probe = _BaselineProbe();
    final boundary = RenderRepaintBoundary(child: probe);
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final renderView = RenderView(
      view: view,
      child: RenderPositionedBox(alignment: Alignment.topLeft, child: boundary),
      configuration: ViewConfiguration(
        logicalConstraints: BoxConstraints.loose(const Size(2000, 2000)),
      ),
    );
    final pipeline = PipelineOwner()..rootNode = renderView;
    renderView.prepareInitialFrame();
    final build = BuildOwner(focusManager: FocusManager());
    final root = RenderObjectToWidgetAdapter<RenderBox>(
      container: probe,
      child: MediaQuery(
        data: const MediaQueryData(),
        child: Directionality(textDirection: TextDirection.ltr, child: child),
      ),
    ).attachToRenderTree(build);
    build
      ..buildScope(root)
      ..finalizeTree();
    pipeline
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
    final size = boundary.size;
    final baseline = probe.baseline ?? size.height;
    final image = await boundary.toImage(pixelRatio: _rasterScale);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    build
      ..buildScope(
        root,
        () => root.update(
          RenderObjectToWidgetAdapter<RenderBox>(container: probe),
        ),
      )
      ..finalizeTree();
    pipeline.rootNode = null;
    return _Raster(
      pw.MemoryImage(png!.buffer.asUint8List()),
      size.width,
      size.height,
      size.height - baseline,
    );
  }

  // --- Layout. ---

  /// The laid out document as a PDF, from what [prepare] has gathered.
  Future<Uint8List> save({required bool compress}) {
    final document = pw.Document(
      title: note.titleText,
      creator: 'Kapy Notes',
      compress: compress,
    );
    document.addPage(page());
    return document.save();
  }

  pw.MultiPage page() => pw.MultiPage(
    pageFormat: format,
    theme: pw.ThemeData.withFont(base: fonts.face(AppFonts.ui).font),
    margin: const pw.EdgeInsets.fromLTRB(
      20 * _mm,
      18 * _mm,
      20 * _mm,
      10 * _mm,
    ),
    maxPages: 1000,
    footer: _footer,
    build: (_) => [_titleBlock(), ..._body()],
  );

  pw.Widget _footer(pw.Context context) {
    final style = _textStyle(body.copyWith(size: 7.5, color: _faint));
    return pw.Container(
      height: 8 * _mm,
      alignment: pw.Alignment.bottomCenter,
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Flexible(
            child: context.pageNumber > 1
                ? pw.Text(note.titleText, style: style, maxLines: 1)
                : pw.SizedBox(),
          ),
          pw.SizedBox(width: 12),
          pw.Text(
            '${context.pageNumber} of ${context.pagesCount}',
            style: style,
          ),
        ],
      ),
    );
  }

  pw.Widget _titleBlock() => pw.Padding(
    padding: pw.EdgeInsets.only(bottom: size * 1.3),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.RichText(text: pw.TextSpan(children: _spans(note.title, titleLook))),
        pw.SizedBox(height: size * 0.35),
        pw.Text(
          note.dateLine,
          style: _textStyle(_Look(family: AppFonts.ui, size: 8, color: _faint)),
        ),
      ],
    ),
  );

  List<pw.Widget> _body() {
    final widgets = <pw.Widget>[];
    final blocks = note.blocks;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final next = i + 1 < blocks.length ? blocks[i + 1] : null;
      // A heading brings its own space above it, so an empty line before one
      // adds none.
      if (block is PrintLine &&
          block.marker == null &&
          block.quote == 0 &&
          block.runs.every((run) => run.text.trim().isEmpty) &&
          next is PrintLine &&
          next.kind == PrintLineKind.heading) {
        continue;
      }
      // A heading moves to the next page with the line after it, when that
      // line is short enough to go along.
      if (block is PrintLine &&
          block.kind == PrintLineKind.heading &&
          next is PrintLine &&
          next.runs.fold<int>(0, (sum, run) => sum + run.text.length) <= 400) {
        widgets.add(
          pw.Inseparable(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [..._block(block), ..._block(next)],
            ),
          ),
        );
        i++;
        continue;
      }
      widgets.addAll(_block(block));
    }
    return widgets;
  }

  List<pw.Widget> _block(PrintBlock block) => switch (block) {
    PrintLine() => _line(block),
    PrintAttachment() => _attachment(block),
    _ => [_part(block)],
  };

  pw.Widget _part(PrintBlock block) => switch (block) {
    PrintLine() || PrintAttachment() => throw StateError(
      'lines and attachments are laid out by _block',
    ),
    PrintTable() => _table(block),
    PrintCode() => _code(block),
    PrintRule() => pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: size * 0.8),
      child: pw.Divider(height: 0.5, thickness: 0.5, color: _hairline),
    ),
    PrintFormula(:final tex) => pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: size * 0.5),
      child: pw.Center(child: _rasterImage(_rasterKey('${r'$$'}$tex', body))),
    ),
    PrintImage() => _image(block),
    PrintDrawing() => _drawing(block),
  };

  _Look _lineLook(PrintLine line) => switch (line.kind) {
    PrintLineKind.heading => _heading(line.level),
    PrintLineKind.subtitle => body.copyWith(
      size: size * 0.92,
      italic: true,
      color: _soft,
    ),
    PrintLineKind.text => line.quote > 0 ? body.copyWith(color: _soft) : body,
  };

  _Look _cellLook({required bool header}) =>
      body.copyWith(size: size * 13 / 15, bold: header);

  _Look _runLook(PrintRun run, _Look look) {
    var result = look;
    if (run.code) {
      result = codeLook.copyWith(size: look.size * 13 / 15, color: look.color);
    }
    if (run.bold) result = result.copyWith(bold: true);
    if (run.italic) result = result.copyWith(italic: true);
    if (run.quiet) result = result.copyWith(color: _faint);
    return result;
  }

  pw.TextStyle _textStyle(_Look look, {pw.TextDecoration? decoration}) {
    final face = fonts.face(look.family, bold: look.bold, italic: look.italic);
    return pw.TextStyle(
      font: face.font,
      fontSize: look.size,
      color: look.color,
      decoration: decoration,
      decorationColor: look.color,
      decorationThickness: 0.6,
      lineSpacing: look.size * 0.42,
    );
  }

  List<pw.InlineSpan> _spans(List<PrintRun> runs, _Look look) {
    final spans = <pw.InlineSpan>[];
    for (final (index, run) in runs.indexed) {
      final runLook = _runLook(run, look);
      if (run.math) {
        spans.add(_rasterSpan(_rasterKey('${r'$'}${run.text}', runLook)));
        continue;
      }
      final decoration = pw.TextDecoration.combine([
        if (run.strike) pw.TextDecoration.lineThrough,
        if (run.underline) pw.TextDecoration.underline,
      ]);
      for (final (piece, drawn) in _pieces(run.text, runLook)) {
        spans.add(
          drawn
              ? pw.TextSpan(
                  text: piece,
                  style: _textStyle(runLook, decoration: decoration),
                )
              : _rasterSpan(_rasterKey(piece, runLook)),
        );
      }
      if (run.address case final address?
          when index == runs.length - 1 || runs[index + 1].address != address) {
        spans.add(
          pw.TextSpan(
            text: ' (${address.replaceFirst(RegExp('^https?://'), '')})',
            style: _textStyle(
              body.copyWith(
                family: AppFonts.ui,
                size: look.size * 0.78,
                color: _faint,
              ),
            ),
          ),
        );
      }
    }
    return spans;
  }

  pw.InlineSpan _rasterSpan(String key) {
    final raster = _rasters[key]!;
    return pw.WidgetSpan(
      baseline: -raster.descent,
      child: pw.Image(raster.image, width: raster.width, height: raster.height),
    );
  }

  pw.Widget _rasterImage(String key) {
    final raster = _rasters[key]!;
    return pw.Image(raster.image, width: raster.width, height: raster.height);
  }

  /// A plain line is its words alone, so a paragraph longer than a page can
  /// still break between its lines; anything drawn beside them goes whole.
  List<pw.Widget> _line(PrintLine line) {
    final look = _lineLook(line);
    final words = line.runs.every((run) => run.text.trim().isEmpty)
        ? pw.SizedBox(height: look.size * 1.42)
        : pw.RichText(
            text: pw.TextSpan(children: _spans(line.runs, look)),
            overflow: pw.TextOverflow.span,
          );
    final top = line.kind == PrintLineKind.heading
        ? look.size * (line.level <= 1 ? 1.3 : 1.15)
        : 0.0;

    final bottom = look.size * 0.3;
    if (line.result == null && line.marker == null && line.quote == 0) {
      return [
        if (top > 0) pw.SizedBox(height: top),
        words,
        pw.SizedBox(height: bottom),
      ];
    }

    pw.Widget content = words;
    if (line.result case final result?) {
      content = pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          // The words take what they need, up to most of the line, and the
          // leader the rest, so every pill ends at the right margin.
          pw.ConstrainedBox(
            constraints: pw.BoxConstraints(
              maxWidth: (_contentWidth - line.depth * markerRoom) * 0.7,
            ),
            child: words,
          ),
          pw.SizedBox(width: 8),
          pw.Expanded(child: pw.Container(height: 0.5, color: _leader)),
          pw.SizedBox(width: 8),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 5.5,
              vertical: 1.5,
            ),
            decoration: pw.BoxDecoration(
              color: result.isTotal ? null : _wash,
              border: result.isTotal
                  ? pw.Border.all(color: _ink, width: 0.75)
                  : null,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(7)),
            ),
            child: pw.Text(
              result.text,
              style: _textStyle(
                _Look(
                  family: AppFonts.ui,
                  size: size * 0.86,
                  bold: result.isTotal,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (line.marker case final marker?) {
      content = pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: markerRoom,
            height: look.size * 1.42,
            child: pw.Align(
              alignment: pw.Alignment.centerLeft,
              child: _marker(marker, look, line.depth),
            ),
          ),
          pw.Expanded(child: content),
        ],
      );
    }

    content = pw.Padding(
      padding: pw.EdgeInsets.only(
        left: line.depth * markerRoom,
        top: top,
        bottom: bottom,
      ),
      child: content,
    );
    if (line.quote == 0) return [content];
    return [
      pw.Container(
        margin: pw.EdgeInsets.only(left: (line.quote - 1) * 10),
        padding: const pw.EdgeInsets.only(left: 10),
        decoration: const pw.BoxDecoration(
          border: pw.Border(left: pw.BorderSide(color: _quoteBar, width: 2)),
        ),
        child: content,
      ),
    ];
  }

  pw.Widget _marker(PrintMarker marker, _Look look, int depth) {
    final box = look.size * 16 / 15;
    return switch (marker) {
      PrintCheckbox(:final checked) => pw.SizedBox(
        width: box,
        height: box,
        child: pw.CustomPaint(
          size: PdfPoint(box, box),
          painter: (canvas, size) {
            final r = size.x / 2;
            if (checked) {
              canvas
                ..setFillColor(_ink)
                ..drawEllipse(r, r, r, r)
                ..fillPath()
                ..setStrokeColor(PdfColors.white)
                ..setLineWidth(box * 0.1)
                ..setLineCap(PdfLineCap.round)
                ..setLineJoin(PdfLineJoin.round)
                ..moveTo(size.x * 0.29, size.y * 0.49)
                ..lineTo(size.x * 0.43, size.y * 0.35)
                ..lineTo(size.x * 0.72, size.y * 0.65)
                ..strokePath();
            } else {
              final stroke = box * 0.08;
              canvas
                ..setStrokeColor(_soft)
                ..setLineWidth(stroke)
                ..drawEllipse(r, r, r - stroke / 2, r - stroke / 2)
                ..strokePath();
            }
          },
        ),
      ),
      PrintNumber(:final label) => pw.Text(
        label,
        style: _textStyle(look.copyWith(bold: true, color: _soft)),
      ),
      // A dot, then a ring, then a square, as the page draws them.
      PrintBullet() => pw.Padding(
        padding: pw.EdgeInsets.only(left: box * 0.3),
        child: pw.Container(
          width: box * 0.34,
          height: box * 0.34,
          decoration: pw.BoxDecoration(
            shape: depth % 3 == 2 ? pw.BoxShape.rectangle : pw.BoxShape.circle,
            color: depth % 3 == 1 ? null : _ink,
            border: depth % 3 == 1
                ? pw.Border.all(color: _ink, width: box * 0.06)
                : null,
          ),
        ),
      ),
    };
  }

  pw.Widget _table(PrintTable table) {
    final columns = table.columns;
    final sized = table.sized
        ? table.columnWidths(
            room: _contentWidth,
            charWidth: _cellLook(header: false).size * 0.62,
            padding: 7,
          )
        : null;
    pw.Alignment align(int column) => switch (column < table.aligns.length
        ? table.aligns[column]
        : MarkdownCellAlign.start) {
      MarkdownCellAlign.end => pw.Alignment.centerRight,
      MarkdownCellAlign.center => pw.Alignment.center,
      _ => pw.Alignment.centerLeft,
    };
    final box = pw.DecoratedBox(
      decoration: const pw.BoxDecoration(
        border: pw.Border.fromBorderSide(
          pw.BorderSide(color: _hairline, width: 0.5),
        ),
        borderRadius: pw.BorderRadius.all(_corner),
      ),
      child: pw.Table(
        border: const pw.TableBorder(
          horizontalInside: pw.BorderSide(color: _hairline, width: 0.5),
        ),
        columnWidths: {
          for (var i = 0; i < columns; i++)
            i: sized == null
                ? pw.FlexColumnWidth(table.wantedCharacters(i).toDouble())
                : pw.FixedColumnWidth(sized[i]),
        },
        children: [
          for (final (index, row) in table.rows.indexed)
            pw.TableRow(
              repeat: index == 0,
              decoration: index == 0
                  ? const pw.BoxDecoration(
                      color: _headerWash,
                      borderRadius: pw.BorderRadius.vertical(top: _corner),
                    )
                  : null,
              children: [
                for (var column = 0; column < columns; column++)
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4.5,
                    ),
                    alignment: align(column),
                    child: pw.RichText(
                      textAlign: switch (align(column)) {
                        pw.Alignment.centerRight => pw.TextAlign.right,
                        pw.Alignment.center => pw.TextAlign.center,
                        _ => pw.TextAlign.left,
                      },
                      text: pw.TextSpan(
                        children: column < row.length
                            ? _spans(row[column], _cellLook(header: index == 0))
                            : const [],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: size * 0.5),
      child: sized == null
          ? box
          : pw.Align(
              alignment: pw.Alignment.centerLeft,
              child: pw.SizedBox(
                width: sized.fold<double>(0, (sum, width) => sum + width),
                child: box,
              ),
            ),
    );
  }

  pw.Widget _code(PrintCode code) {
    final style = _textStyle(codeLook);
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: size * 0.4),
      child: pw.DecoratedBox(
        decoration: const pw.BoxDecoration(
          border: pw.Border.fromBorderSide(
            pw.BorderSide(color: _hairline, width: 0.5),
          ),
          borderRadius: pw.BorderRadius.all(_corner),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            for (final (index, line) in code.lines.indexed)
              pw.Container(
                padding: pw.EdgeInsets.fromLTRB(
                  9,
                  index == 0 ? 7 : 0.75,
                  9,
                  index == code.lines.length - 1 ? 7 : 0.75,
                ),
                child: pw.Text(line.isEmpty ? ' ' : line, style: style),
              ),
          ],
        ),
      ),
    );
  }

  pw.Widget _image(PrintImage block) {
    final provider = _images[block.image.hash];
    final ref = block.image;
    final aspect = ref.width > 0 && ref.height > 0
        ? ref.height / ref.width
        : 0.75;
    var width = _contentWidth * ref.widthFactor;
    var height = width * aspect;
    final tallest = _contentHeight * 0.9;
    if (height > tallest) {
      height = tallest;
      width = height / aspect;
    }
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: size * 0.5),
      child: pw.ClipRRect(
        horizontalRadius: _corner.x,
        verticalRadius: _corner.y,
        child: provider == null
            ? pw.Container(
                width: width,
                height: height,
                color: _wash,
                alignment: pw.Alignment.center,
                child: pw.Text(
                  'Picture not on this device',
                  style: _textStyle(
                    body.copyWith(family: AppFonts.ui, size: 8, color: _faint),
                  ),
                ),
              )
            : pw.Image(
                provider,
                width: width,
                height: height,
                fit: pw.BoxFit.cover,
              ),
      ),
    );
  }

  /// The label in its outline, then what a voice note says as a paragraph
  /// of its own, so a long one can run onto the next page.
  List<pw.Widget> _attachment(PrintAttachment block) => [
    pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: size * 0.3),
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: _hairline, width: 0.5),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        ),
        child: pw.Text(
          block.label,
          style: _textStyle(
            body.copyWith(family: AppFonts.ui, size: size * 0.86, color: _soft),
          ),
        ),
      ),
    ),
    if (block.words case final words?) ...[
      pw.RichText(
        text: pw.TextSpan(children: _spans([PrintRun(words)], body)),
        overflow: pw.TextOverflow.span,
      ),
      pw.SizedBox(height: size * 0.3),
    ],
  ];

  pw.Widget _drawing(PrintDrawing block) {
    final drawing = block.note.drawing!;
    final bounds = drawing.bounds;
    if (bounds == null || bounds.isEmpty) return pw.SizedBox();
    final room = Size(_contentWidth, _contentHeight - 30 * size / 10.5 - 20);
    final scale = math.min(
      room.width / bounds.width,
      room.height / bounds.height,
    );
    final fit = Size(bounds.width * scale, bounds.height * scale);
    final face = fonts.face(
      writingFont == WritingFont.mixed ? AppFonts.hand : writingFont.fontFamily,
    );
    final painting = pw.CustomPaint(
      size: PdfPoint(fit.width, fit.height),
      painter: (canvas, area) {
        double x(double value) => (value - bounds.left) * scale;
        double y(double value) => area.y - (value - bounds.top) * scale;
        for (final element in drawing.elements) {
          final color = PdfColor.fromInt(element.color ?? 0xFF1A1A1A);
          canvas
            ..setStrokeColor(color)
            ..setFillColor(color)
            ..setLineWidth(element.width * scale)
            ..setLineCap(PdfLineCap.round)
            ..setLineJoin(PdfLineJoin.round);
          final points = element.offsets.toList();
          switch (element.kind) {
            case DrawKind.pen:
              if (points.isEmpty) continue;
              canvas.moveTo(x(points.first.dx), y(points.first.dy));
              if (points.length == 1) {
                canvas.lineTo(x(points.first.dx) + 0.01, y(points.first.dy));
              }
              for (var i = 1; i < points.length - 1; i++) {
                final from = i == 1
                    ? points.first
                    : (points[i - 1] + points[i]) / 2;
                final control = points[i];
                final to = (points[i] + points[i + 1]) / 2;
                canvas.curveTo(
                  x(from.dx + (control.dx - from.dx) * 2 / 3),
                  y(from.dy + (control.dy - from.dy) * 2 / 3),
                  x(to.dx + (control.dx - to.dx) * 2 / 3),
                  y(to.dy + (control.dy - to.dy) * 2 / 3),
                  x(to.dx),
                  y(to.dy),
                );
              }
              if (points.length > 1) {
                canvas.lineTo(x(points.last.dx), y(points.last.dy));
              }
              canvas.strokePath();
            case DrawKind.rect:
              final box = element.bounds;
              final corner = math.min(8, box.shortestSide / 4) * scale;
              canvas
                ..drawRRect(
                  x(box.left),
                  y(box.bottom),
                  box.width * scale,
                  box.height * scale,
                  corner,
                  corner,
                )
                ..strokePath();
            case DrawKind.ellipse:
              final box = element.bounds;
              canvas
                ..drawEllipse(
                  x(box.center.dx),
                  y(box.center.dy),
                  box.width * scale / 2,
                  box.height * scale / 2,
                )
                ..strokePath();
            case DrawKind.line || DrawKind.arrow:
              final from = element.pointAt(0);
              final to = element.pointAt(1);
              canvas
                ..moveTo(x(from.dx), y(from.dy))
                ..lineTo(x(to.dx), y(to.dy));
              final length = (to - from).distance;
              if (element.kind == DrawKind.arrow && length > 0) {
                final head = math.min(length / 2, 10 + element.width * 2.5);
                final angle = (to - from).direction;
                canvas
                  ..moveTo(
                    x(to.dx + head * math.cos(angle + math.pi * 5 / 6)),
                    y(to.dy + head * math.sin(angle + math.pi * 5 / 6)),
                  )
                  ..lineTo(x(to.dx), y(to.dy))
                  ..lineTo(
                    x(to.dx + head * math.cos(angle - math.pi * 5 / 6)),
                    y(to.dy + head * math.sin(angle - math.pi * 5 / 6)),
                  );
              }
              canvas.strokePath();
            case DrawKind.text:
              continue;
          }
        }
      },
    );
    return pw.Center(
      child: pw.SizedBox(
        width: fit.width,
        height: fit.height,
        child: pw.Stack(
          children: [
            painting,
            for (final element in drawing.elements)
              if (element.kind == DrawKind.text)
                pw.Positioned(
                  left: (element.pointAt(0).dx - bounds.left) * scale,
                  top: (element.pointAt(0).dy - bounds.top) * scale,
                  child: pw.Text(
                    element.text,
                    style: pw.TextStyle(
                      font: face.font,
                      fontSize: element.fontSize * scale,
                      color: PdfColor.fromInt(element.color ?? 0xFF1A1A1A),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Remembers its child's alphabetic baseline, which can only be asked for
/// while the child is being laid out.
class _BaselineProbe extends RenderProxyBox {
  double? baseline;

  @override
  void performLayout() {
    super.performLayout();
    baseline = child?.getDistanceToBaseline(TextBaseline.alphabetic);
  }
}
