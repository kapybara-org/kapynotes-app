import 'dart:isolate';

import '../calc/engine.dart';
import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../data/shown_results.dart';
import '../ui/editor/markdown_editing.dart'
    show markdownTableColumnWidth, markdownTableDashes;
import '../ui/editor/markdown_syntax.dart';
import '../ui/sidebar_timestamp.dart';

/// A note read for paper: what each line of it prints as, top to bottom.
///
/// Built from the same reading the editor makes of the note (its markdown,
/// its formatting and its calculator results), so the page says what the
/// screen says, without anything only a caret shows.
class NotePrint {
  const NotePrint({
    required this.title,
    required this.dateLine,
    required this.blocks,
  });

  /// The note's first line, set as its title; also the footer's from page 2.
  final List<PrintRun> title;
  final String dateLine;
  final List<PrintBlock> blocks;

  String get titleText => title.map((run) => run.text).join().trim();

  /// Reads [note]. Calculator results print only where the note shows them:
  /// while [showResults] is on, the note's own calculations aren't hidden
  /// ([calculationsHidden]), and only on the lines that show one. [day] is
  /// the day the note was given, where it has one.
  factory NotePrint.read(
    Note note, {
    required bool markdown,
    required bool showResults,
    required bool calculationsHidden,
    required CalcEngine engine,
    DateTime? day,
  }) {
    final analysis = noteAnalysis(note, markdown: markdown);
    final results = showResults
        ? shownResults(
            note,
            analysis,
            engine: engine,
            calculationsHidden: calculationsHidden,
          )
        : const <int, LineResult>{};
    return _Reader(note, analysis, results).read(describeDate(note, day));
  }

  /// [read] on another isolate, so that reading a long note doesn't hold the
  /// app: the same page, from the engine as it is now.
  static Future<NotePrint> readAway(
    Note note, {
    required bool markdown,
    required bool showResults,
    required bool calculationsHidden,
    required CalcEngine engine,
    DateTime? day,
  }) {
    final away = engine.snapshot();
    return Isolate.run(
      () => NotePrint.read(
        note,
        markdown: markdown,
        showResults: showResults,
        calculationsHidden: calculationsHidden,
        engine: away,
        day: day,
      ),
    );
  }

  /// "Tuesday, 1 December 2026 · 15:38": the header's line spelt out, since
  /// paper outlives the week that makes "Tue 1" enough. A note given another
  /// day says that day alone, as the header does.
  static String describeDate(Note note, DateTime? day) {
    final edited = note.updatedAt.toLocal();
    final written = DateTime(edited.year, edited.month, edited.day);
    final shown = day ?? written;
    final date = '${SidebarTimestamp.fullDay(shown)} ${shown.year}';
    return shown == written
        ? '$date · ${SidebarTimestamp.clock(edited)}'
        : date;
  }
}

/// Words set one way.
class PrintRun {
  const PrintRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.underline = false,
    this.code = false,
    this.quiet = false,
    this.math = false,
    this.address,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool strike;
  final bool underline;
  final bool code;

  /// Grey, as a ticked task's words and the last two heading levels are.
  final bool quiet;

  /// TeX, which prints as the formula it writes.
  final bool math;

  /// Where a link goes, printed after its words when they don't say it.
  final String? address;

  PrintRun withText(String text) => PrintRun(
    text,
    bold: bold,
    italic: italic,
    strike: strike,
    underline: underline,
    code: code,
    quiet: quiet,
    math: math,
    address: address,
  );

  bool sameLook(PrintRun other) =>
      other.bold == bold &&
      other.italic == italic &&
      other.strike == strike &&
      other.underline == underline &&
      other.code == code &&
      other.quiet == quiet &&
      other.math == math &&
      other.address == address;

  @override
  bool operator ==(Object other) =>
      other is PrintRun && other.text == text && sameLook(other);

  @override
  int get hashCode => Object.hash(
    text,
    bold,
    italic,
    strike,
    underline,
    code,
    quiet,
    math,
    address,
  );

  @override
  String toString() => 'PrintRun($text)';
}

sealed class PrintBlock {
  const PrintBlock();
}

/// How a line is set as a whole.
enum PrintLineKind { text, heading, subtitle }

/// What sits before a list item's words.
sealed class PrintMarker {
  const PrintMarker();
}

class PrintBullet extends PrintMarker {
  const PrintBullet();
}

class PrintNumber extends PrintMarker {
  const PrintNumber(this.label);

  /// As written: "1." or "3)".
  final String label;
}

class PrintCheckbox extends PrintMarker {
  const PrintCheckbox({required this.checked});

  final bool checked;
}

/// One line of the note: a paragraph, a heading, a list item, a quote.
class PrintLine extends PrintBlock {
  const PrintLine(
    this.runs, {
    this.kind = PrintLineKind.text,
    this.level = 1,
    this.depth = 0,
    this.marker,
    this.quote = 0,
    this.result,
  });

  final List<PrintRun> runs;
  final PrintLineKind kind;

  /// A heading's level, 1 to 6.
  final int level;

  /// How deeply a list item is nested, from 0.
  final int depth;
  final PrintMarker? marker;

  /// How many quotes the line sits in.
  final int quote;

  /// The calculator's answer to this line, as its pill shows it.
  final LineResult? result;
}

class PrintTable extends PrintBlock {
  const PrintTable(this.rows, this.aligns, {this.widths = const []});

  /// The header row first.
  final List<List<List<PrintRun>>> rows;
  final List<MarkdownCellAlign> aligns;

  /// The width a person set on each column, in characters, or null where
  /// the column fits its words.
  final List<int?> widths;

  int get columns =>
      rows.fold(0, (most, row) => row.length > most ? row.length : most);

  int? widthOf(int column) => column < widths.length ? widths[column] : null;

  bool get sized => widths.any((width) => width != null);

  /// How many characters [column] wants: what a person set, or its longest
  /// cell up to 40.
  int wantedCharacters(int column) {
    if (widthOf(column) case final set?) return set;
    var longest = 1;
    for (final row in rows) {
      if (column >= row.length) continue;
      final length = row[column].fold<int>(
        0,
        (sum, run) => sum + run.text.length,
      );
      if (length > longest) longest = length;
    }
    return longest > 40 ? 40 : longest;
  }

  /// Each column's width across [room]. A table nobody sized spreads across
  /// all of it in proportion to its words. A sized one keeps its sizes, at
  /// [charWidth] a character plus [padding] either side, and is narrowed in
  /// proportion only when it would be wider than [room].
  List<double> columnWidths({
    required double room,
    required double charWidth,
    required double padding,
  }) {
    final wanted = [
      for (var column = 0; column < columns; column++)
        wantedCharacters(column).toDouble(),
    ];
    if (!sized) {
      final total = wanted.fold<double>(0, (sum, width) => sum + width);
      return [for (final width in wanted) room * width / total];
    }
    final natural = [
      for (final width in wanted) width * charWidth + padding * 2,
    ];
    final total = natural.fold<double>(0, (sum, width) => sum + width);
    if (total <= room) return natural;
    return [for (final width in natural) width * room / total];
  }
}

class PrintCode extends PrintBlock {
  const PrintCode(this.lines);

  final List<String> lines;
}

class PrintRule extends PrintBlock {
  const PrintRule();
}

/// A formula set apart on lines of its own.
class PrintFormula extends PrintBlock {
  const PrintFormula(this.tex);

  final String tex;
}

class PrintImage extends PrintBlock {
  const PrintImage(this.image);

  final NoteImageRef image;
}

/// A voice note, a video or a file: what it is, and its length or name,
/// then what a voice note says, where it has been written out.
class PrintAttachment extends PrintBlock {
  const PrintAttachment(this.label, {required this.kind, this.words});

  final String label;
  final PrintAttachmentKind kind;
  final String? words;

  static PrintAttachment? of(NoteAttachmentRef ref) => switch (ref) {
    NoteVoiceRef(:final durationMs, :final transcript) => PrintAttachment(
      'Voice note · ${_length(durationMs)}',
      kind: PrintAttachmentKind.recording,
      words: switch (transcript?.text.trim()) {
        final String words when words.isNotEmpty => words,
        _ => null,
      },
    ),
    NoteVideoRef(:final durationMs) => PrintAttachment(
      'Video · ${_length(durationMs)}',
      kind: PrintAttachmentKind.video,
    ),
    NoteFileRef(:final name) => PrintAttachment(
      name,
      kind: PrintAttachmentKind.file,
    ),
    NoteMeetingRef(:final durationMs, :final transcript) => PrintAttachment(
      'Meeting recording · ${_length(durationMs)}',
      kind: PrintAttachmentKind.recording,
      words: switch (transcript?.text.trim()) {
        final String words when words.isNotEmpty => words,
        _ => null,
      },
    ),
    NoteImageRef() || NoteUnknownRef() => null,
  };

  static String _length(int ms) {
    final seconds = (ms / 1000).round();
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

/// What a [PrintAttachment] is: a voice note and a meeting's sound are both
/// recordings.
enum PrintAttachmentKind { recording, video, file }

/// A drawing's canvas, under its title.
class PrintDrawing extends PrintBlock {
  const PrintDrawing(this.note);

  final Note note;
}

class _Reader {
  _Reader(this.note, this.analysis, this.results);

  final Note note;
  final MarkdownAnalysis analysis;
  final Map<int, LineResult> results;

  String get text => note.body;

  late final Map<int, NoteAttachmentRef> _attachments = {
    for (final ref in note.attachments) ref.offset: ref,
  };

  static const int _placeholder = 0xFFFC;

  NotePrint read(String dateLine) {
    final lines = <(int, int)>[];
    var start = 0;
    while (true) {
      final newline = text.indexOf('\n', start);
      lines.add((start, newline < 0 ? text.length : newline));
      if (newline < 0) break;
      start = newline + 1;
    }

    final title = _runs(lines.first.$1, lines.first.$2);
    if (note.isDrawing) {
      return NotePrint(
        title: title,
        dateLine: dateLine,
        blocks: [PrintDrawing(note)],
      );
    }

    final blocks = <PrintBlock>[];
    final code = <String>[];
    void endCode() {
      if (code.isEmpty) return;
      blocks.add(PrintCode(List.of(code)));
      code.clear();
    }

    for (var index = 1; index < lines.length; index++) {
      final (lineStart, lineEnd) = lines[index];
      final table = analysis.tables
          .where((table) => table.start <= lineStart && table.end > lineStart)
          .firstOrNull;
      if (table != null) {
        endCode();
        if (table.rows.first.start >= lineStart) blocks.add(_table(table));
        continue;
      }
      final codeBlock = _block(MarkdownBlockKind.code, lineStart);
      if (codeBlock != null) {
        final fences = analysis.fencesOf(codeBlock);
        final fence =
            fences != null &&
            (fences.open.start == lineStart ||
                fences.close?.start == lineStart);
        if (!fence) code.add(text.substring(lineStart, lineEnd));
        continue;
      }
      endCode();
      if (_block(MarkdownBlockKind.rule, lineStart) != null) {
        blocks.add(const PrintRule());
        continue;
      }
      final formula = analysis.maths
          .where(
            (math) =>
                math.display && math.start < lineEnd && math.end > lineStart,
          )
          .firstOrNull;
      if (formula != null) {
        if (formula.start >= lineStart) blocks.add(PrintFormula(formula.tex));
        continue;
      }
      blocks.addAll(_line(index, lineStart, lineEnd));
    }
    endCode();
    return NotePrint(title: title, dateLine: dateLine, blocks: blocks);
  }

  List<PrintBlock> _line(int index, int lineStart, int lineEnd) {
    final item = analysis.listItems
        .where((item) => item.lineStart == lineStart)
        .firstOrNull;
    final from = item?.wordsStart ?? lineStart;
    final runs = _runs(from, lineEnd);
    final attachments = [
      for (var at = from; at < lineEnd; at++)
        if (text.codeUnitAt(at) == _placeholder) ?_attachments[at],
    ];
    final hasWords = runs.any((run) => run.text.trim().isNotEmpty);
    final level = _headingLevel(lineStart, lineEnd);
    return [
      if (hasWords || attachments.isEmpty)
        PrintLine(
          runs,
          kind: level != null
              ? PrintLineKind.heading
              : _formatKind(lineStart, lineEnd),
          level: level ?? 1,
          depth: item?.depth ?? 0,
          marker: item == null ? null : _marker(item),
          quote: _quoteDepth(lineStart),
          result: results[index],
        ),
      for (final ref in attachments)
        if (ref is NoteImageRef) PrintImage(ref) else ?PrintAttachment.of(ref),
    ];
  }

  PrintMarker _marker(MarkdownListItem item) {
    if (item.box case final box?) {
      final task = analysis.tasks.where((task) => task.box == box).firstOrNull;
      return PrintCheckbox(checked: task?.checked ?? false);
    }
    if (item.ordered) {
      return PrintNumber(
        text.substring(item.markerStart, item.markerEnd).trim(),
      );
    }
    return const PrintBullet();
  }

  PrintLineKind _formatKind(int lineStart, int lineEnd) {
    for (final format in note.formats) {
      if (format.start >= lineEnd || format.end <= lineStart) continue;
      if (format.format == NoteFormat.heading) return PrintLineKind.heading;
      if (format.format == NoteFormat.subtitle) return PrintLineKind.subtitle;
    }
    return PrintLineKind.text;
  }

  static const _headings = [
    MarkdownStyle.heading1,
    MarkdownStyle.heading2,
    MarkdownStyle.heading3,
    MarkdownStyle.heading4,
    MarkdownStyle.heading5,
    MarkdownStyle.heading6,
  ];

  /// The level of a markdown heading on the line, or null when it is none.
  int? _headingLevel(int lineStart, int lineEnd) {
    for (final span in analysis.spans) {
      if (span.end <= lineStart || span.start >= lineEnd) continue;
      final level = _headings.indexOf(span.style);
      if (level >= 0) return level + 1;
    }
    return null;
  }

  int _quoteDepth(int lineStart) {
    var depth = 0;
    for (final block in analysis.blocks) {
      if (block.kind == MarkdownBlockKind.quote &&
          block.start <= lineStart &&
          block.end > lineStart &&
          block.depth > depth) {
        depth = block.depth;
      }
    }
    return depth;
  }

  MarkdownBlock? _block(MarkdownBlockKind kind, int lineStart) => analysis
      .blocks
      .where(
        (block) =>
            block.kind == kind &&
            block.start <= lineStart &&
            block.end > lineStart,
      )
      .firstOrNull;

  PrintTable _table(MarkdownTable table) => PrintTable(
    [
      for (final row in table.rows)
        [for (final cell in row.cells) _runs(cell.start, cell.end)],
    ],
    table.aligns,
    widths: [
      for (final dashes in markdownTableDashes(text, table))
        markdownTableColumnWidth(dashes),
    ],
  );

  /// The words from [start] to [end] as they read: hidden syntax, list
  /// markers and attachment placeholders left out, and each stretch set the
  /// way the note sets it.
  List<PrintRun> _runs(int start, int end) {
    final hidden = List<bool>.filled(end - start, false);
    void hide(int from, int to) {
      for (var at = from < start ? start : from; at < to && at < end; at++) {
        hidden[at - start] = true;
      }
    }

    for (final conceal in analysis.conceals) {
      if (conceal.end > start && conceal.start < end) {
        hide(conceal.start, conceal.end);
      }
    }
    for (final ornament in analysis.ornaments) {
      if (ornament.kind != MarkdownOrnamentKind.codeSpan &&
          ornament.end > start &&
          ornament.start < end) {
        hide(ornament.start, ornament.end);
      }
    }
    bool within(int from, int to) => to > start && from < end;
    final maths = [
      for (final math in analysis.maths)
        if (!math.display && math.start >= start && math.end <= end) math,
    ];
    final spans = [
      for (final span in analysis.spans)
        if (within(span.start, span.end)) span,
    ];
    final formats = [
      for (final format in note.formats)
        if (within(format.start, format.end)) format,
    ];
    final links = [
      for (final link in analysis.links)
        if (within(link.start, link.end)) link,
    ];
    final urls = [
      for (final url in analysis.urls)
        if (within(url.start, url.end)) url,
    ];

    final runs = <PrintRun>[];
    final buffer = StringBuffer();
    PrintRun? look;
    void flush() {
      if (buffer.isNotEmpty && look != null) {
        runs.add(look.withText(buffer.toString()));
      }
      buffer.clear();
    }

    for (var at = start; at < end; at++) {
      final math = maths.where((math) => math.start == at).firstOrNull;
      if (math != null) {
        flush();
        look = null;
        runs.add(PrintRun(math.tex, math: true));
        at = math.end - 1;
        continue;
      }
      if (hidden[at - start] || text.codeUnitAt(at) == _placeholder) continue;
      bool marked(MarkdownStyle wanted) => spans.any(
        (span) => span.style == wanted && span.start <= at && span.end > at,
      );
      bool formatted(NoteFormat wanted) => formats.any(
        (format) =>
            format.format == wanted && format.start <= at && format.end > at,
      );
      final link = links
          .where((link) => link.start <= at && link.end > at)
          .firstOrNull;
      final here = PrintRun(
        '',
        bold:
            marked(MarkdownStyle.strong) ||
            marked(MarkdownStyle.tableHeader) ||
            formatted(NoteFormat.bold),
        italic: marked(MarkdownStyle.emphasis) || formatted(NoteFormat.italic),
        strike:
            marked(MarkdownStyle.strikethrough) ||
            marked(MarkdownStyle.doneTask),
        underline:
            marked(MarkdownStyle.underline) ||
            link != null ||
            urls.any((url) => url.start <= at && url.end > at),
        code: marked(MarkdownStyle.code),
        quiet:
            marked(MarkdownStyle.doneTask) ||
            marked(MarkdownStyle.heading5) ||
            marked(MarkdownStyle.heading6),
        address: link == null ? null : _address(link),
      );
      if (look == null || !look.sameLook(here)) {
        flush();
        look = here;
      }
      buffer.writeCharCode(text.codeUnitAt(at));
    }
    flush();
    return runs;
  }

  /// The address a link prints after its words, or null when its words are
  /// the address already.
  String? _address(MarkdownLink link) {
    final address = link.destination.trim();
    if (address.isEmpty) return null;
    String bare(String value) => value
        .replaceFirst(RegExp(r'^[a-z]+://', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^mailto:', caseSensitive: false), '')
        .replaceFirst(RegExp(r'/$'), '');
    final words = text.substring(link.start, link.end).trim();
    return bare(words) == bare(address) ? null : address;
  }
}
