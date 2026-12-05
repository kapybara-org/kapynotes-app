import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';

import '../print/note_print.dart';
import '../ui/editor/markdown_syntax.dart' show MarkdownCellAlign;

/// A picture ready to go into a Word document: PNG or JPEG bytes and the
/// size in pixels they open at.
class DocxPicture {
  const DocxPicture(this.bytes, this.extension, this.width, this.height);

  final Uint8List bytes;

  /// `png` or `jpeg`, the two every word processor opens.
  final String extension;
  final int width;
  final int height;
}

/// Writes [note] as a Word document (.docx): the same blocks the printed
/// page shows, as real headings, lists, tables and pictures.
///
/// Plain WordprocessingML that Word, Pages, Google Docs and LibreOffice all
/// read. It names only fonts every one of them has or swaps for a match
/// (Arial, and Courier New for code), so it reads the same on a computer
/// without the app's own. Pictures come from [pictures] by hash, and a
/// drawing note's canvas from [drawing]; a picture missing from them says
/// so in words. Pure, so it can run off the main isolate.
Uint8List buildNoteDocx(
  NotePrint note, {
  required PdfPageFormat format,
  Map<String, DocxPicture> pictures = const {},
  DocxPicture? drawing,
}) => _Docx(note, format, pictures, drawing).build();

/// Twips per PDF point.
const int _twip = 20;

/// EMUs per twip, the unit a picture's size is given in.
const int _emu = 635;

const String _font = 'Arial';
const String _mono = 'Courier New';
const String _symbols = 'Segoe UI Symbol';
const String _ink = '1A1A1A';
const String _soft = '5E5E5E';
const String _faint = '8C8C8C';
const String _hairline = 'DADADA';
const String _wash = 'F1F1F1';
const String _headerWash = 'F3F3F3';
const String _quoteBar = 'BDBDBD';

/// A list level's step in from the margin: the page's 27 beside 15, as on
/// paper.
const int _step = 378;
const int _quoteStep = 284;

/// Marks for the three bullet levels, as the printed page draws them.
const _bullets = ['\u2022', '\u25E6', '\u25AA'];

class _Docx {
  _Docx(this.note, this.format, this.pictures, this.drawing);

  final NotePrint note;
  final PdfPageFormat format;
  final Map<String, DocxPicture> pictures;
  final DocxPicture? drawing;

  final _body = StringBuffer();
  final _rels = <(String, String, String, bool)>[];
  final _media = <String, Uint8List>{};
  final _mediaRel = <String, String>{};
  final _nums = <(int, int, int)>[];
  var _pictureId = 0;

  late final int _pageWidth = (format.width * _twip).round();
  late final int _pageHeight = (format.height * _twip).round();
  static const int _side = 1134;
  static const int _top = 1020;
  static const int _bottom = 1247;
  late final int _contentWidth = _pageWidth - _side * 2;
  late final int _contentHeight = _pageHeight - _top - _bottom;

  /// Every numbered list that starts in the note gets its own numbering, so
  /// each counts from its own first number. Keyed by depth while it runs.
  final _openNumbers = <int, (int, String)>{};

  String _rel(String type, String target, {bool external = false}) {
    final id = 'rId${_rels.length + 10}';
    _rels.add((id, type, target, external));
    return id;
  }

  Uint8List build() {
    if (note.title.any((run) => run.text.trim().isNotEmpty)) {
      _paragraph(note.title, style: 'Title');
    }
    _paragraph([PrintRun(note.dateLine)], style: 'NoteDate');
    for (final block in note.blocks) {
      _block(block);
    }
    final footer = _rel(_relFooter, 'footer1.xml');
    _body.write(
      '<w:sectPr><w:footerReference w:type="default" r:id="$footer"/>'
      '<w:pgSz w:w="$_pageWidth" w:h="$_pageHeight"/>'
      '<w:pgMar w:top="$_top" w:right="$_side" w:bottom="$_bottom" '
      'w:left="$_side" w:header="567" w:footer="567" w:gutter="0"/>'
      '</w:sectPr>',
    );

    final archive = Archive();
    void add(String path, String xml) =>
        archive.add(ArchiveFile.bytes(path, utf8.encode(xml)));
    add('[Content_Types].xml', _contentTypes());
    add('_rels/.rels', _packageRels);
    add('docProps/core.xml', _core());
    add('docProps/app.xml', _app);
    add(
      'word/document.xml',
      '$_xmlHead<w:document $_namespaces><w:body>$_body</w:body></w:document>',
    );
    add('word/styles.xml', _styles());
    add('word/numbering.xml', _numbering());
    add('word/settings.xml', _settings);
    add('word/footer1.xml', _footer);
    add('word/_rels/document.xml.rels', _documentRels());
    for (final MapEntry(key: name, value: bytes) in _media.entries) {
      archive.add(ArchiveFile.bytes('word/media/$name', bytes));
    }
    return ZipEncoder().encodeBytes(archive);
  }

  // --- Blocks. ---

  void _block(PrintBlock block) {
    switch (block) {
      case PrintLine():
        _line(block);
      case PrintTable():
        _openNumbers.clear();
        _table(block);
      case PrintCode(:final lines):
        _openNumbers.clear();
        final shown = lines.isEmpty ? const [''] : lines;
        for (final (index, line) in shown.indexed) {
          final before = index == 0 ? 120 : 0;
          final after = index == shown.length - 1 ? 160 : 0;
          _body.write(
            '<w:p><w:pPr><w:pStyle w:val="SourceCode"/>'
            '<w:spacing w:before="$before" w:after="$after"/></w:pPr>',
          );
          _body.write(_run(line));
          _body.write('</w:p>');
        }
      case PrintRule():
        _openNumbers.clear();
        _body.write('<w:p><w:pPr><w:pStyle w:val="Divider"/></w:pPr></w:p>');
      case PrintFormula(:final tex):
        _openNumbers.clear();
        _body.write('<w:p><w:pPr><w:pStyle w:val="Formula"/></w:pPr>');
        _body.write(_run(tex));
        _body.write('</w:p>');
      case PrintImage(:final image):
        _openNumbers.clear();
        final picture = pictures[image.hash];
        if (picture == null) {
          _note('Picture not on this device');
        } else {
          _picture(image.hash, picture, widthFactor: image.widthFactor);
        }
      case PrintAttachment(:final label, :final words):
        _openNumbers.clear();
        _body.write('<w:p><w:pPr><w:pStyle w:val="Attachment"/></w:pPr>');
        _body.write(_run(label));
        _body.write('</w:p>');
        if (words != null) _paragraph([PrintRun(words)]);
      case PrintDrawing():
        if (drawing case final canvas?) {
          _picture('drawing', canvas, centred: true);
        }
    }
  }

  void _note(String words) {
    _body.write('<w:p><w:pPr><w:pStyle w:val="Missing"/></w:pPr>');
    _body.write(_run(words));
    _body.write('</w:p>');
  }

  void _line(PrintLine line) {
    final marker = line.marker;
    final empty = line.runs.every((run) => run.text.trim().isEmpty);
    if (marker == null && !empty) _openNumbers.clear();
    final style = switch (line.kind) {
      PrintLineKind.heading => 'Heading${line.level.clamp(1, 6)}',
      PrintLineKind.subtitle => 'Subtitle',
      PrintLineKind.text => line.quote > 0 ? 'Quote' : null,
    };
    final quoteIndent = line.quote * _quoteStep;
    final pPr = StringBuffer();
    if (style != null) pPr.write('<w:pStyle w:val="$style"/>');
    String? glyph;
    switch (marker) {
      case PrintBullet():
        _openNumbers.removeWhere((depth, _) => depth >= line.depth);
        pPr.write(_numPr(1, line.depth));
      case PrintNumber(:final label):
        _openNumbers.removeWhere((depth, _) => depth > line.depth);
        final close = label.endsWith(')') ? ')' : '.';
        final open = _openNumbers[line.depth];
        final int id;
        if (open != null && open.$2 == close) {
          id = open.$1;
        } else {
          final start =
              int.tryParse(label.replaceAll(RegExp(r'[^0-9]'), '')) ?? 1;
          id = _nums.length + 2;
          _nums.add((id, close == ')' ? 2 : 1, start));
          _openNumbers[line.depth] = (id, close);
          _depths[id] = line.depth;
        }
        pPr.write(_numPr(id, line.depth));
      case PrintCheckbox(:final checked):
        _openNumbers.removeWhere((depth, _) => depth >= line.depth);
        glyph = checked ? '\u2611' : '\u2610';
      case null:
    }
    if (line.result != null) {
      pPr.write(
        '<w:tabs><w:tab w:val="right" w:leader="dot" w:pos="$_contentWidth"/></w:tabs>',
      );
    }
    if (marker != null) {
      final left = quoteIndent + (line.depth + 1) * _step;
      pPr.write('<w:ind w:left="$left" w:hanging="$_step"/>');
    } else if (line.quote > 0) {
      pPr.write('<w:ind w:left="$quoteIndent"/>');
    }
    _body.write('<w:p>');
    if (pPr.isNotEmpty) _body.write('<w:pPr>$pPr</w:pPr>');
    if (glyph != null) {
      _body.write(
        '<w:r><w:rPr><w:rFonts w:ascii="$_symbols" w:hAnsi="$_symbols" '
        'w:eastAsia="$_symbols" w:cs="$_symbols"/></w:rPr>'
        '<w:t>$glyph</w:t></w:r><w:r><w:tab/></w:r>',
      );
    }
    _runs(line.runs);
    if (line.result case final result?) {
      _body.write('<w:r><w:tab/></w:r>');
      _body.write(
        _run(
          result.text,
          props: result.isTotal
              ? '<w:b/><w:bCs/>'
              : '<w:shd w:val="clear" w:color="auto" w:fill="$_wash"/>',
        ),
      );
    }
    _body.write('</w:p>');
  }

  String _numPr(int id, int depth) =>
      '<w:numPr><w:ilvl w:val="${depth.clamp(0, 8)}"/><w:numId w:val="$id"/></w:numPr>';

  void _paragraph(List<PrintRun> runs, {String? style}) {
    _body.write('<w:p>');
    if (style != null) _body.write('<w:pPr><w:pStyle w:val="$style"/></w:pPr>');
    _runs(runs);
    _body.write('</w:p>');
  }

  void _table(PrintTable table) {
    final columns = table.columns;
    if (columns == 0) return;
    final widths = [
      for (final width in table.columnWidths(
        room: _contentWidth.toDouble(),
        charWidth: 110,
        padding: 140,
      ))
        width.round(),
    ];
    final total = widths.fold<int>(0, (sum, width) => sum + width);
    final border = 'w:val="single" w:sz="4" w:space="0" w:color="$_hairline"';
    _body.write(
      '<w:tbl><w:tblPr><w:tblW w:w="$total" w:type="dxa"/>'
      '<w:tblBorders><w:top $border/><w:left $border/><w:bottom $border/>'
      '<w:right $border/><w:insideH $border/><w:insideV $border/></w:tblBorders>'
      '<w:tblLayout w:type="fixed"/>'
      '<w:tblCellMar><w:top w:w="90" w:type="dxa"/><w:left w:w="140" w:type="dxa"/>'
      '<w:bottom w:w="90" w:type="dxa"/><w:right w:w="140" w:type="dxa"/></w:tblCellMar>'
      '<w:tblLook w:val="0020" w:firstRow="1" w:lastRow="0" w:firstColumn="0" '
      'w:lastColumn="0" w:noHBand="1" w:noVBand="1"/></w:tblPr><w:tblGrid>',
    );
    for (final width in widths) {
      _body.write('<w:gridCol w:w="$width"/>');
    }
    _body.write('</w:tblGrid>');
    for (final (index, row) in table.rows.indexed) {
      final header = index == 0;
      _body.write('<w:tr><w:trPr><w:cantSplit/>');
      if (header) _body.write('<w:tblHeader/>');
      _body.write('</w:trPr>');
      for (var column = 0; column < columns; column++) {
        _body.write(
          '<w:tc><w:tcPr><w:tcW w:w="${widths[column]}" w:type="dxa"/>',
        );
        if (header) {
          _body.write(
            '<w:shd w:val="clear" w:color="auto" w:fill="$_headerWash"/>',
          );
        }
        _body.write('</w:tcPr><w:p><w:pPr><w:pStyle w:val="TableText"/>');
        final align = column < table.aligns.length
            ? table.aligns[column]
            : MarkdownCellAlign.start;
        switch (align) {
          case MarkdownCellAlign.end:
            _body.write('<w:jc w:val="right"/>');
          case MarkdownCellAlign.center:
            _body.write('<w:jc w:val="center"/>');
          default:
        }
        _body.write('</w:pPr>');
        if (column < row.length) _runs(row[column], bold: header);
        _body.write('</w:p></w:tc>');
      }
      _body.write('</w:tr>');
    }
    _body.write('</w:tbl>');
    // Word runs two tables that touch into one; a quiet line keeps them apart.
    _body.write('<w:p><w:pPr><w:pStyle w:val="TableGap"/></w:pPr></w:p>');
  }

  void _picture(
    String key,
    DocxPicture picture, {
    double widthFactor = 1,
    bool centred = false,
  }) {
    final rel = _mediaRel[key] ??= () {
      final name = 'image${_media.length + 1}.${picture.extension}';
      _media[name] = picture.bytes;
      return _rel(_relImage, 'media/$name');
    }();
    final aspect = picture.width > 0 && picture.height > 0
        ? picture.height / picture.width
        : 0.75;
    var width = _contentWidth * widthFactor.clamp(0.1, 1.0);
    var height = width * aspect;
    final tallest = _contentHeight * 0.9;
    if (height > tallest) {
      height = tallest;
      width = height / aspect;
    }
    final cx = (width * _emu).round();
    final cy = (height * _emu).round();
    final id = ++_pictureId;
    _body.write('<w:p>');
    if (centred) _body.write('<w:pPr><w:jc w:val="center"/></w:pPr>');
    _body.write(
      '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
      '<wp:extent cx="$cx" cy="$cy"/><wp:effectExtent l="0" t="0" r="0" b="0"/>'
      '<wp:docPr id="$id" name="Picture $id" descr="${centred ? 'Drawing' : 'Picture'}"/>'
      '<wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>'
      '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
      '<pic:pic><pic:nvPicPr><pic:cNvPr id="$id" name="Picture $id"/><pic:cNvPicPr/></pic:nvPicPr>'
      '<pic:blipFill><a:blip r:embed="$rel"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
      '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
      '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
      '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>',
    );
  }

  // --- Runs. ---

  void _runs(List<PrintRun> runs, {bool bold = false}) {
    for (var i = 0; i < runs.length; i++) {
      final run = runs[i];
      final address = run.address;
      if (address != null) {
        // The words a link covers, together, then the link itself.
        var end = i;
        while (end + 1 < runs.length && runs[end + 1].address == address) {
          end++;
        }
        final target = _linkTarget(address);
        if (target == null) {
          for (var at = i; at <= end; at++) {
            _body.write(_styledRun(runs[at], bold: bold));
          }
          _body.write(_run(' ($address)', props: '<w:color w:val="$_faint"/>'));
        } else {
          final id = _rel(_relLink, target, external: true);
          _body.write('<w:hyperlink r:id="$id" w:history="1">');
          for (var at = i; at <= end; at++) {
            _body.write(_styledRun(runs[at], bold: bold, link: true));
          }
          _body.write('</w:hyperlink>');
        }
        i = end;
        continue;
      }
      final bare = run.underline && !run.code
          ? _linkTarget(run.text.trim())
          : null;
      if (bare != null && _looksLikeAddress(run.text.trim())) {
        final id = _rel(_relLink, bare, external: true);
        _body.write('<w:hyperlink r:id="$id" w:history="1">');
        _body.write(_styledRun(run, bold: bold, link: true));
        _body.write('</w:hyperlink>');
        continue;
      }
      _body.write(_styledRun(run, bold: bold));
    }
  }

  String _styledRun(PrintRun run, {bool bold = false, bool link = false}) {
    final props = StringBuffer();
    if (link) {
      props.write('<w:rStyle w:val="Hyperlink"/>');
    } else if (run.code) {
      props.write('<w:rStyle w:val="VerbatimChar"/>');
    }
    if (run.math) {
      props.write('<w:rFonts w:ascii="Cambria Math" w:hAnsi="Cambria Math"/>');
    }
    if (run.bold || bold) props.write('<w:b/><w:bCs/>');
    if (run.italic || run.math) props.write('<w:i/><w:iCs/>');
    if (run.strike) props.write('<w:strike/>');
    if (run.quiet) props.write('<w:color w:val="$_faint"/>');
    if (run.underline && !link) props.write('<w:u w:val="single"/>');
    return _run(run.text, props: props.toString());
  }

  /// A run of [text], with tabs and line breaks as Word's own.
  static String _run(String text, {String props = ''}) {
    final out = StringBuffer('<w:r>');
    if (props.isNotEmpty) out.write('<w:rPr>$props</w:rPr>');
    final pieces = text.split(RegExp(r'(?=[\t\n])|(?<=[\t\n])'));
    for (final piece in pieces) {
      if (piece == '\t') {
        out.write('<w:tab/>');
      } else if (piece == '\n') {
        out.write('<w:br/>');
      } else if (piece.isNotEmpty) {
        out.write('<w:t xml:space="preserve">${_escape(piece)}</w:t>');
      }
    }
    out.write('</w:r>');
    return out.toString();
  }

  static bool _looksLikeAddress(String text) =>
      RegExp(r'^(https?://|www\.)\S+$', caseSensitive: false).hasMatch(text);

  /// Where a link may go from a document: the web and email only. Anything
  /// else prints its address after its words, as on paper.
  static String? _linkTarget(String address) {
    var value = address.trim();
    if (RegExp(r'^www\.', caseSensitive: false).hasMatch(value)) {
      value = 'https://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'mailto' && uri.path.isNotEmpty) return uri.toString();
    if ((scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty) {
      return uri.toString();
    }
    return null;
  }

  // --- Parts. ---

  String _contentTypes() {
    final types = {for (final name in _media.keys) name.split('.').last};
    return '$_xmlHead<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '${types.map((type) => '<Default Extension="$type" ContentType="image/$type"/>').join()}'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
        '<Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>'
        '<Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>'
        '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
        '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
        '</Types>';
  }

  String _documentRels() {
    final out = StringBuffer(
      '$_xmlHead<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="$_relBase/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="$_relBase/numbering" Target="numbering.xml"/>'
      '<Relationship Id="rId3" Type="$_relBase/settings" Target="settings.xml"/>',
    );
    for (final (id, type, target, external) in _rels) {
      out.write(
        '<Relationship Id="$id" Type="$type" Target="${_escape(target)}"'
        '${external ? ' TargetMode="External"' : ''}/>',
      );
    }
    out.write('</Relationships>');
    return out.toString();
  }

  String _core() =>
      '$_xmlHead<cp:coreProperties '
      'xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:title>${_escape(note.titleText)}</dc:title></cp:coreProperties>';

  String _numbering() {
    final out = StringBuffer('$_xmlHead<w:numbering xmlns:w="$_w">');
    String level(int depth, String format, String text, {String? font}) =>
        '<w:lvl w:ilvl="$depth"><w:start w:val="1"/><w:numFmt w:val="$format"/>'
        '<w:lvlText w:val="${_escape(text)}"/><w:lvlJc w:val="left"/>'
        '<w:pPr><w:ind w:left="${(depth + 1) * _step}" w:hanging="$_step"/></w:pPr>'
        '${font == null ? '' : '<w:rPr><w:rFonts w:ascii="$font" w:hAnsi="$font" w:cs="$font"/></w:rPr>'}'
        '</w:lvl>';
    out.write(
      '<w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>',
    );
    for (var depth = 0; depth < 9; depth++) {
      out.write(level(depth, 'bullet', _bullets[depth % 3], font: _font));
    }
    out.write('</w:abstractNum>');
    for (final (id, close) in const [(1, '.'), (2, ')')]) {
      out.write(
        '<w:abstractNum w:abstractNumId="$id"><w:multiLevelType w:val="hybridMultilevel"/>',
      );
      for (var depth = 0; depth < 9; depth++) {
        out.write(level(depth, 'decimal', '%${depth + 1}$close'));
      }
      out.write('</w:abstractNum>');
    }
    out.write('<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>');
    for (final (id, abstract, start) in _nums) {
      out.write('<w:num w:numId="$id"><w:abstractNumId w:val="$abstract"/>');
      for (var depth = 0; depth < 9; depth++) {
        out.write(
          '<w:lvlOverride w:ilvl="$depth"><w:startOverride w:val="${depth == _depthOf(id) ? start : 1}"/></w:lvlOverride>',
        );
      }
      out.write('</w:num>');
    }
    out.write('</w:numbering>');
    return out.toString();
  }

  final _depths = <int, int>{};

  int _depthOf(int id) => _depths[id] ?? 0;

  String _styles() {
    String size(double points) => '${(points * 2).round()}';
    const body = 10.5;
    String paragraph(
      String id,
      String name, {
      String pPr = '',
      String rPr = '',
      String basedOn = 'Normal',
      bool heading = false,
    }) =>
        '<w:style w:type="paragraph" w:styleId="$id"><w:name w:val="$name"/>'
        '<w:basedOn w:val="$basedOn"/><w:next w:val="Normal"/>'
        '${heading ? '' : '<w:uiPriority w:val="99"/>'}<w:qFormat/>'
        '${pPr.isEmpty ? '' : '<w:pPr>$pPr</w:pPr>'}'
        '${rPr.isEmpty ? '' : '<w:rPr>$rPr</w:rPr>'}</w:style>';
    String heading(int level) {
      final points =
          body *
          switch (level) {
            1 => 22,
            2 => 19,
            3 => 17,
            _ => 15,
          } /
          15;
      return paragraph(
        'Heading$level',
        'heading $level',
        heading: true,
        pPr:
            '<w:keepNext/><w:keepLines/>'
            '<w:spacing w:before="${level == 1 ? 320 : 240}" w:after="80"/>'
            '<w:outlineLvl w:val="${level - 1}"/>',
        rPr:
            '<w:b/><w:bCs/><w:color w:val="${level >= 5 ? _soft : _ink}"/>'
            '<w:sz w:val="${size(points)}"/><w:szCs w:val="${size(points)}"/>',
      );
    }

    final border = 'w:val="single" w:sz="4" w:space="4" w:color="$_hairline"';
    return '$_xmlHead<w:styles xmlns:w="$_w">'
        '<w:docDefaults><w:rPrDefault><w:rPr>'
        '<w:rFonts w:ascii="$_font" w:hAnsi="$_font" w:eastAsia="$_font" w:cs="$_font"/>'
        '<w:color w:val="$_ink"/><w:sz w:val="${size(body)}"/><w:szCs w:val="${size(body)}"/>'
        '<w:lang w:val="en-US"/>'
        '</w:rPr></w:rPrDefault><w:pPrDefault><w:pPr>'
        '<w:spacing w:after="80" w:line="288" w:lineRule="auto"/>'
        '</w:pPr></w:pPrDefault></w:docDefaults>'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>'
        '${paragraph('Title', 'Title', pPr: '<w:spacing w:after="40"/>', rPr: '<w:b/><w:bCs/><w:sz w:val="${size(20)}"/><w:szCs w:val="${size(20)}"/>')}'
        '${paragraph('NoteDate', 'Date', pPr: '<w:spacing w:after="280"/>', rPr: '<w:color w:val="$_faint"/><w:sz w:val="16"/><w:szCs w:val="16"/>')}'
        '${[for (var level = 1; level <= 6; level++) heading(level)].join()}'
        '${paragraph('Subtitle', 'Subtitle', rPr: '<w:i/><w:iCs/><w:color w:val="$_soft"/><w:sz w:val="${size(body * 0.92)}"/>')}'
        '${paragraph('Quote', 'Quote', pPr: '<w:pBdr><w:left w:val="single" w:sz="12" w:space="8" w:color="$_quoteBar"/></w:pBdr>', rPr: '<w:color w:val="$_soft"/>')}'
        '${paragraph('SourceCode', 'Source Code', pPr: '<w:pBdr><w:top $border/><w:left $border/><w:bottom $border/><w:right $border/></w:pBdr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/><w:ind w:left="113" w:right="113"/>', rPr: '<w:rFonts w:ascii="$_mono" w:hAnsi="$_mono" w:eastAsia="$_mono" w:cs="$_mono"/><w:sz w:val="${size(body * 13 / 15)}"/><w:szCs w:val="${size(body * 13 / 15)}"/>')}'
        '${paragraph('Divider', 'Divider', pPr: '<w:pBdr><w:bottom w:val="single" w:sz="4" w:space="1" w:color="$_hairline"/></w:pBdr><w:spacing w:before="120" w:after="200" w:line="120" w:lineRule="exact"/>')}'
        '${paragraph('Formula', 'Formula', pPr: '<w:jc w:val="center"/>', rPr: '<w:rFonts w:ascii="Cambria Math" w:hAnsi="Cambria Math"/><w:i/><w:iCs/>')}'
        '${paragraph('Attachment', 'Attachment', pPr: '<w:spacing w:before="60" w:after="60"/>', rPr: '<w:color w:val="$_soft"/><w:sz w:val="${size(body * 0.86)}"/><w:szCs w:val="${size(body * 0.86)}"/>')}'
        '${paragraph('Missing', 'Missing picture', rPr: '<w:i/><w:iCs/><w:color w:val="$_faint"/>')}'
        '${paragraph('TableText', 'Table text', pPr: '<w:spacing w:after="0" w:line="264" w:lineRule="auto"/>', rPr: '<w:sz w:val="${size(body * 13 / 15)}"/><w:szCs w:val="${size(body * 13 / 15)}"/>')}'
        '${paragraph('TableGap', 'Table gap', pPr: '<w:spacing w:after="0" w:line="160" w:lineRule="exact"/>')}'
        '<w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"><w:name w:val="Default Paragraph Font"/><w:uiPriority w:val="1"/><w:semiHidden/></w:style>'
        '<w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:basedOn w:val="DefaultParagraphFont"/><w:uiPriority w:val="99"/><w:rPr><w:color w:val="0B57D0"/><w:u w:val="single"/></w:rPr></w:style>'
        '<w:style w:type="character" w:styleId="VerbatimChar"><w:name w:val="Verbatim Char"/><w:basedOn w:val="DefaultParagraphFont"/><w:uiPriority w:val="99"/><w:rPr><w:rFonts w:ascii="$_mono" w:hAnsi="$_mono" w:eastAsia="$_mono" w:cs="$_mono"/><w:shd w:val="clear" w:color="auto" w:fill="$_wash"/></w:rPr></w:style>'
        '</w:styles>';
  }
}

String _escape(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    final allowed =
        rune == 0x9 ||
        rune == 0xA ||
        rune == 0xD ||
        (rune >= 0x20 && rune <= 0xD7FF) ||
        (rune >= 0xE000 && rune <= 0xFFFD && rune != 0xFFFC) ||
        (rune >= 0x10000 && rune <= 0x10FFFF);
    if (!allowed) continue;
    switch (rune) {
      case 0x26:
        out.write('&amp;');
      case 0x3C:
        out.write('&lt;');
      case 0x3E:
        out.write('&gt;');
      case 0x22:
        out.write('&quot;');
      default:
        out.writeCharCode(rune);
    }
  }
  return out.toString();
}

const _xmlHead = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const _relBase =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _relImage = '$_relBase/image';
const _relLink = '$_relBase/hyperlink';
const _relFooter = '$_relBase/footer';
const _namespaces =
    'xmlns:w="$_w" '
    'xmlns:r="$_relBase" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"';

const _packageRels =
    '$_xmlHead<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="$_relBase/officeDocument" Target="word/document.xml"/>'
    '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
    '<Relationship Id="rId3" Type="$_relBase/extended-properties" Target="docProps/app.xml"/>'
    '</Relationships>';

const _app =
    '$_xmlHead<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">'
    '<Application>Kapy Notes</Application></Properties>';

const _settings =
    '$_xmlHead<w:settings xmlns:w="$_w">'
    '<w:defaultTabStop w:val="720"/>'
    '<w:characterSpacingControl w:val="doNotCompress"/>'
    '<w:compat><w:compatSetting w:name="compatibilityMode" '
    'w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat>'
    '</w:settings>';

/// "2 of 5" at the foot of each page, as on paper.
const _footer =
    '$_xmlHead<w:ftr xmlns:w="$_w"><w:p><w:pPr><w:jc w:val="right"/></w:pPr>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="begin"/></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="separate"/></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:t>1</w:t></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="end"/></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:t xml:space="preserve"> of </w:t></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="begin"/></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:instrText xml:space="preserve"> NUMPAGES </w:instrText></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="separate"/></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:t>1</w:t></w:r>'
    '<w:r><w:rPr><w:color w:val="$_faint"/><w:sz w:val="15"/></w:rPr><w:fldChar w:fldCharType="end"/></w:r>'
    '</w:p></w:ftr>';
