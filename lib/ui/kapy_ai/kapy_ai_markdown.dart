import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/meeting_brief.dart';

import '../../ai/answer_handles.dart';
import '../../ai/answer_markdown.dart';
import '../../calc/engine.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../editor/results_gutter.dart';
import 'kapy_ai_media.dart';
import 'kapy_ai_parts.dart';
import 'punycode.dart';

/// An answer, drawn from the Markdown a model writes ([answerBlocks]):
/// paragraphs, headings, bullet, numbered and task lists, quotes, tables,
/// rules, fenced code with a Copy button, and bold, italic, struck, code and
/// linked words.
///
/// An answer is untrusted text, so this is deliberately small and owns every
/// rule rather than handing the text to a general renderer: there is no HTML
/// and nothing fetched, so `<img>` or `<script>` stays the literal
/// characters it was. The only picture is one of the person's own, by the
/// handle the answer kept ([picture]). A link is live only for http, https
/// and mailto, opens only when it is clicked, and opens outside the app; a
/// link to one of the person's notes shows that note's own title and opens
/// it ([noteTitle]); any other scheme (`javascript:`, `file:`, an app's own)
/// is left as its words.
///
/// It is live only when its address is written in [sources], too. A note
/// someone else wrote can ask the model for a link that carries the person's
/// other notes in its query, one click from leaving; an address nobody gave
/// the model is printed after its words, to read or copy, and opens nothing.
class KapyAiMarkdown extends StatefulWidget {
  const KapyAiMarkdown(
    this.text, {
    super.key,
    required this.sources,
    this.style,
    this.streaming = false,
    this.launch = _openOutside,
    this.links = const [],
    this.onLink,
    this.noteTitle,
    this.onOpenNote,
    this.picture,
    this.media,
    this.calc,
  });

  final String text;

  /// The title now of a note the answer links to (`kapy:note/<noteId>`),
  /// shown in place of the words the model gave it, and what opens it. A
  /// link to a note this gives no title for, unknown, deleted or hidden, is
  /// its words and opens nothing.
  final String? Function(String noteId)? noteTitle;
  final ValueChanged<String>? onOpenNote;

  /// The person's own picture the answer shows by the handle it kept. One
  /// this gives none for, or that comes to nothing, is its words.
  final Future<Uint8List?>? Function(String handle)? picture;

  /// The person's own video, recording or file the answer shows by the
  /// handle it kept, drawn as its note draws it where the page gives
  /// [KapyAnswerMediaScope]. One this gives none for is its words.
  final AnswerMediaShown? Function(String handle)? media;

  /// What the note's own calculator shows for a sum: each line's result
  /// and the total. Without it, or while it can't read the lines, a sum is
  /// its lines as written.
  final ({Map<int, LineResult> lines, LineResult? total})? Function(
    AnswerCalc calc,
  )?
  calc;

  /// For an answer about a meeting: the meetings, notes and tasks whose
  /// names it underlines, each opening through [onLink] (V10).
  final List<KapyLink> links;
  final ValueChanged<KapyLink>? onLink;

  /// While the answer is still being written: what has not closed yet is
  /// held back rather than shown as its marks.
  final bool streaming;

  /// The body's type, where it is not [TextRole.reading].
  final TextStyle? style;

  /// What was sent with the question this answers: the question and the
  /// notes it read, from `KapyAi.linkSources`.
  final String sources;

  /// Opens a link the reader clicked. Replaced in tests.
  final Future<void> Function(Uri uri) launch;

  static Future<void> _openOutside(Uri uri) async {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// [url] if it may be opened: a web address with a host, or mail.
  static Uri? safeLink(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    return switch (uri.scheme.toLowerCase()) {
      'http' || 'https' when uri.host.isNotEmpty => uri,
      'mailto' when uri.path.isNotEmpty => uri,
      _ => null,
    };
  }

  static String _unescaped(String host) {
    try {
      return Uri.decodeComponent(host);
    } on FormatException {
      return host;
    }
  }

  /// Where [uri] really goes, to print beside its words: the host of a web
  /// address, the address of mail. Null when [label] already says it, so
  /// "example.com" is not followed by "(example.com)".
  ///
  /// The words of a link are whatever the model, or a note it was shown,
  /// chose to write, so they say nothing about the address. The host is the
  /// part a reader can check at a glance, and it is shown as the network
  /// sees it (Punycode, `xn--`), so a lookalike with a letter from another
  /// alphabet shows as itself. The words are compared in that form too, and
  /// a host written with such a letter is always shown, even under words that
  /// spell it the same way: that is what a lookalike's own words do.
  static String? destination(Uri uri, String label) {
    final said = label.trim().toLowerCase();
    if (uri.scheme.toLowerCase() == 'mailto') {
      return said.replaceFirst('mailto:', '') == uri.path.toLowerCase()
          ? null
          : uri.path;
    }
    final written = _unescaped(uri.host);
    final host = asciiHost(written);
    final named = asciiHost(
      said
          .replaceFirst(RegExp(r'^https?://'), '')
          .split(RegExp(r'[/?#]'))
          .first,
    ).replaceFirst('www.', '');
    final plain = written.runes.every((rune) => rune < 128);
    return plain && named == host.replaceFirst('www.', '') ? null : host;
  }

  @override
  State<KapyAiMarkdown> createState() => _KapyAiMarkdownState();
}

class _KapyAiMarkdownState extends State<KapyAiMarkdown> {
  /// A link's tap handler lives as long as the build that made it.
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final palette = context.palette;
    final body = widget.style ?? TextRole.reading.inColor(palette.textPrimary);
    return _column(
      answerBlocks(widget.text, streaming: widget.streaming),
      body,
    );
  }

  Widget _column(List<AnswerBlock> blocks, TextStyle body) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, block) in blocks.indexed) ...[
        if (i > 0) SizedBox(height: _gap(blocks[i - 1], block)),
        _block(block, body),
      ],
    ],
  );

  /// The room above [block]: a list's items sit close, a heading has more
  /// above it than under it.
  static double _gap(AnswerBlock before, AnswerBlock block) =>
      switch ((before, block)) {
        (AnswerItem(), AnswerItem()) => 4,
        (_, AnswerHeading()) => 14,
        (AnswerHeading(), _) => 6,
        _ => 10,
      };

  Widget _block(AnswerBlock block, TextStyle body) {
    final palette = context.palette;
    return switch (block) {
      AnswerParagraph(:final text) => Text.rich(
        TextSpan(children: _spans(text, body)),
      ),
      AnswerHeading(:final level, :final text) => Semantics(
        header: true,
        child: Text.rich(
          TextSpan(children: _spans(text, _heading(level, body))),
        ),
      ),
      AnswerItem() => _item(block, body),
      AnswerQuote(:final blocks) => _quote(blocks, body),
      AnswerCode() => _code(block),
      AnswerTable() => _table(block, body),
      AnswerRule() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Container(height: 1, color: palette.separator),
      ),
      AnswerPicture() => _picture(block, body),
      AnswerCalc() => _calc(block, body),
      AnswerPage() ||
      AnswerChart() ||
      AnswerDiagram() => _column(answerBasicBlocks(block), body),
    };
  }

  /// One of the person's own pictures as it is, while it can be read here,
  /// and otherwise, or until it is, its words.
  Widget _picture(AnswerPicture picture, TextStyle body) {
    final words = _column(answerBasicBlocks(picture), body);
    if (widget.streaming) return words;
    final bytes = widget.picture?.call(picture.handle);
    if (bytes == null) {
      final scope = KapyAnswerMediaScope.maybeOf(context);
      final shown = scope == null ? null : widget.media?.call(picture.handle);
      return shown == null
          ? words
          : Semantics(
              container: true,
              label: picture.words,
              child: KapyAnswerMedia(shown: shown, scope: scope!),
            );
    }
    return FutureBuilder<Uint8List?>(
      future: bytes,
      builder: (context, read) {
        final data = read.data;
        if (data == null) return words;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: _pictureHeight),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.control),
              child: Image.memory(
                data,
                key: ValueKey('kapy-ai-picture-${picture.handle}'),
                semanticLabel: picture.words,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => words,
              ),
            ),
          ),
        );
      },
    );
  }

  /// The tallest a picture in an answer is drawn.
  static const double _pictureHeight = 320;

  /// A sum as a note shows it: each line, with the result the note's own
  /// calculator gives it beside it, and the total it works out under them.
  /// While it is still being written, or with nothing to work it out, its
  /// lines as written.
  Widget _calc(AnswerCalc calc, TextStyle body) {
    final results = calc.open || widget.streaming
        ? null
        : widget.calc?.call(calc);
    final total = results?.total;
    if (results == null || total == null) {
      return _column(answerBasicBlocks(calc), body);
    }
    final palette = context.palette;
    Widget row(String words, LineResult? result, {bool strong = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: _spans(
                      words,
                      strong ? ladder(body, AppWeight.medium)! : body,
                    ),
                  ),
                ),
              ),
              if (result != null && (strong || result.shows)) ...[
                const SizedBox(width: 12),
                ResultChip(
                  result: result,
                  collapsedWidth: ResultChip.widthOf(
                    context,
                    result,
                    look: ResultChipLook.pill,
                  ),
                  look: ResultChipLook.pill,
                ),
              ],
            ],
          ),
        );
    return Container(
      key: const ValueKey('kapy-ai-sum'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: palette.controlBorder),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, line) in calc.lines.indexed)
            row(
              line.amount == null
                  ? line.label
                  : '${line.label}: ${line.amount}',
              results.lines[i],
            ),
          Divider(height: 9, thickness: 1, color: palette.separator),
          row(calc.total ?? 'Total', total, strong: true),
        ],
      ),
    );
  }

  /// A heading's type: a step up from the body for each level above the
  /// third, the third the body's own size, and every one in the heading ink.
  TextStyle _heading(int level, TextStyle body) {
    final size = body.fontSize ?? TextRole.reading.size;
    final grown = switch (level) {
      1 => size + 4,
      2 => size + 2,
      3 => size + 1,
      _ => size,
    };
    return ladder(
      body.copyWith(
        fontSize: grown,
        height: (grown * 1.4).roundToDouble() / grown,
        color: context.palette.textHeading,
        letterSpacing: AppTracking.of(grown),
      ),
      AppWeight.semibold,
    )!;
  }

  Widget _item(AnswerItem item, TextStyle body) {
    final palette = context.palette;
    final size = body.fontSize ?? TextRole.reading.size;
    final line = size * (body.height ?? 1.5);
    final done = item.done;
    final Widget mark = switch (done) {
      final bool done => SizedBox(
        width: 22,
        height: line,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Transform.scale(
            scale: 0.875,
            alignment: Alignment.centerLeft,
            child: Container(
              key: ValueKey(done ? 'kapy-ai-tick-done' : 'kapy-ai-tick-open'),
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                border: Border.all(color: palette.textTertiary, width: 1.25),
                shape: BoxShape.circle,
              ),
              child: done
                  ? KapyIcon(
                      KapyIcons.checkRounded,
                      size: 11,
                      color: palette.textTertiary,
                    )
                  : null,
            ),
          ),
        ),
      ),
      null => SizedBox(
        width: item.number == null ? 14 : 22,
        child: Text(
          item.number ?? (item.depth.isOdd ? '◦' : '•'),
          style: body.copyWith(color: palette.textSecondary),
        ),
      ),
    };
    return Padding(
      padding: EdgeInsets.only(left: 4 + 16.0 * item.depth),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mark,
          Expanded(
            child: Text.rich(
              TextSpan(
                children: _spans(
                  item.text,
                  done == true
                      ? body.copyWith(color: palette.textSecondary)
                      : body,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quote(List<AnswerBlock> blocks, TextStyle body) {
    final palette = context.palette;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 3,
            decoration: BoxDecoration(
              color: palette.quoteBar,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _column(blocks, body.copyWith(color: palette.textSecondary)),
          ),
        ],
      ),
    );
  }

  Widget _code(AnswerCode code) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.codePanel,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      position: DecorationPosition.background,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.control),
          border: Border.all(color: palette.controlBorder),
        ),
        child: Stack(
          children: [
            _SideScroll(
              scrollKey: const ValueKey('kapy-ai-code'),
              padding: EdgeInsets.fromLTRB(10, 8, code.open ? 10 : 48, 8),
              child: Text(
                code.code,
                style: TextStyle(
                  fontFamily: AppFonts.mono,
                  fontFamilyFallback: AppFonts.monoFallback,
                  fontSize: TextRole.secondary.size,
                  height: 19 / TextRole.secondary.size,
                  color: palette.textPrimary,
                ),
              ),
            ),
            if (!code.open) ...[
              Positioned(
                top: 0,
                bottom: 8,
                right: 0,
                width: 48,
                child: ClipRRect(
                  borderRadius: BorderRadius.only(
                    topRight: Radius.circular(AppRadii.control),
                  ),
                  child: DecoratedBox(
                    key: const ValueKey('kapy-ai-code-copy-surface'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        stops: const [0, 16 / 48, 1],
                        colors: [
                          palette.codePanel.withValues(alpha: 0),
                          palette.codePanel,
                          palette.codePanel,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                bottom: 8,
                right: 3,
                width: 26,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final height = math.min(26.0, 2 * (box.maxHeight - 17.5));
                    return Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: EdgeInsets.only(top: 17.5 - height / 2),
                        child: SizedBox(
                          height: height,
                          child: KapyAiIconButton(
                            key: const ValueKey('kapy-ai-code-copy'),
                            icon: KapyIcons.copyRounded,
                            tooltip: 'Copy code',
                            extent: 26,
                            iconSize: 14,
                            radius: AppRadii.control,
                            color: palette.textTertiary,
                            onPressed: () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: code.code),
                                ),
                              );
                              Toast.show(
                                context,
                                'Copied',
                                icon: KapyIcons.copyRounded,
                              );
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// A table as a note draws one: a rounded frame, the header row shaded,
  /// a rule between rows, each column as wide as its words up to a limit
  /// past which they wrap, and the whole scrolled sideways when it is wider
  /// than the panel.
  Widget _table(AnswerTable table, TextStyle body) {
    final palette = context.palette;
    final size = body.fontSize ?? TextRole.reading.size;
    final cellStyle = body.copyWith(
      fontSize: size - 1,
      height: (size + 6) / (size - 1),
    );
    final headStyle = ladder(cellStyle, AppWeight.regular)!;
    Widget cell(String words, int column, TextStyle style) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxCellWidth),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Text.rich(
          TextSpan(children: _spans(words, style)),
          textAlign: switch (table.aligns[column]) {
            AnswerAlign.start => TextAlign.start,
            AnswerAlign.center => TextAlign.center,
            AnswerAlign.end => TextAlign.end,
          },
        ),
      ),
    );
    final edge = BorderSide(color: palette.controlBorder);
    return Align(
      alignment: Alignment.centerLeft,
      child: _SideScroll(
        scrollKey: const ValueKey('kapy-ai-table'),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.fromBorderSide(edge),
            borderRadius: BorderRadius.circular(10),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              defaultVerticalAlignment: TableCellVerticalAlignment.top,
              border: TableBorder(horizontalInside: edge),
              children: [
                TableRow(
                  decoration: BoxDecoration(color: palette.controlBackground),
                  children: [
                    for (final (c, words) in table.header.indexed)
                      cell(words, c, headStyle),
                  ],
                ),
                for (final row in table.rows)
                  TableRow(
                    children: [
                      for (final (c, words) in row.indexed)
                        cell(words, c, cellStyle),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Past this a cell's words wrap.
  static const double maxCellWidth = 260;

  /// [text]'s inline marks as spans in [style]. Bold and italic nest; code
  /// and a link's words are taken as they are.
  List<InlineSpan> _spans(String text, TextStyle style) {
    final palette = context.palette;
    final spans = <InlineSpan>[];
    var at = 0;
    for (final match in inlineMarks.allMatches(text)) {
      if (match.start > at) {
        spans.addAll(_named(text.substring(at, match.start), style));
      }
      at = match.end;
      if (match[1] case final code?) {
        spans.add(
          TextSpan(
            text: code,
            style: style.copyWith(
              fontFamily: AppFonts.mono,
              fontFamilyFallback: AppFonts.monoFallback,
              fontSize: (style.fontSize ?? TextRole.reading.size) - 1,
              backgroundColor: palette.kapyHighlight,
            ),
          ),
        );
      } else if (match[2] ?? match[3] case final bold?) {
        spans.addAll(_spans(bold, ladder(style, AppWeight.regular)!));
      } else if (match[4] ?? match[5] case final italic?) {
        spans.addAll(
          _spans(italic, style.copyWith(fontStyle: FontStyle.italic)),
        );
      } else if (match[6] case final struck?) {
        spans.addAll(
          _spans(
            struck,
            style.copyWith(
              decoration: TextDecoration.lineThrough,
              decorationColor: palette.textTertiary,
            ),
          ),
        );
      } else {
        final label = match[7]!;
        final address = match[8]!;
        if (_noteLinked(address) case final noteId?) {
          final title = widget.streaming
              ? null
              : widget.noteTitle?.call(noteId);
          final open = widget.onOpenNote;
          if (title == null || title.trim().isEmpty || open == null) {
            spans.addAll(_spans(label, style));
            continue;
          }
          final recognizer = TapGestureRecognizer()..onTap = () => open(noteId);
          _recognizers.add(recognizer);
          spans.add(
            TextSpan(
              text: title,
              recognizer: recognizer,
              mouseCursor: SystemMouseCursors.click,
              style: style.copyWith(
                color: palette.accentText,
                decoration: TextDecoration.underline,
                decorationColor: palette.accentText.withValues(alpha: 0.5),
              ),
            ),
          );
          continue;
        }
        final uri = KapyAiMarkdown.safeLink(address);
        if (uri == null) {
          spans.addAll(_spans(label, style));
          continue;
        }
        if (widget.streaming) {
          // Which addresses may open is settled once the answer is: until
          // then a link is its words, drawn as a link, and opens nothing.
          spans.addAll(
            _spans(label, style.copyWith(color: palette.accentText)),
          );
          continue;
        }
        if (!widget.sources.contains(address.trim())) {
          spans.addAll(_spans(label, style));
          if (label.trim() != address.trim()) {
            spans.add(TextSpan(text: ' ($address)', style: style));
          }
          continue;
        }
        final recognizer = TapGestureRecognizer()
          ..onTap = () => unawaited(widget.launch(uri));
        _recognizers.add(recognizer);
        spans.add(
          TextSpan(
            text: label,
            recognizer: recognizer,
            mouseCursor: SystemMouseCursors.click,
            style: style.copyWith(
              color: palette.accentText,
              decoration: TextDecoration.underline,
              decorationColor: palette.accentText.withValues(alpha: 0.5),
            ),
          ),
        );
        if (KapyAiMarkdown.destination(uri, label) case final where?) {
          spans.add(
            TextSpan(
              text: ' ($where)',
              style: style.copyWith(
                color: palette.textTertiary,
                fontSize: (style.fontSize ?? TextRole.reading.size) - 1,
                fontWeight: AppWeight.font(AppWeight.regular),
                fontVariations: AppWeight.wght(AppWeight.regular),
                fontStyle: FontStyle.normal,
              ),
            ),
          );
        }
      }
    }
    if (at < text.length) spans.addAll(_named(text.substring(at), style));
    return spans;
  }

  /// The note [address] links to, when it is a link an answer kept to one of
  /// the person's notes.
  static String? _noteLinked(String address) {
    if (!address.startsWith('kapy:')) return null;
    final kept = AnswerKept.parse(address.substring(5));
    return kept != null && kept.link ? kept.noteId : null;
  }

  /// [text] with each name in [KapyAiMarkdown.links] it holds underlined,
  /// opening what it names: the longest name first where two overlap.
  List<InlineSpan> _named(String text, TextStyle style) {
    final onLink = widget.onLink;
    final links = [
      for (final link in widget.links)
        if (link.title.trim().length >= 3) link,
    ]..sort((a, b) => b.title.length.compareTo(a.title.length));
    if (onLink == null || links.isEmpty || widget.streaming) {
      return [TextSpan(text: text, style: style)];
    }
    final lower = text.toLowerCase();
    final found = <({int start, int end, KapyLink link})>[];
    for (final link in links) {
      final name = link.title.trim().toLowerCase();
      for (var from = lower.indexOf(name); from >= 0;) {
        final end = from + name.length;
        if (!found.any((f) => from < f.end && end > f.start)) {
          found.add((start: from, end: end, link: link));
        }
        from = lower.indexOf(name, end);
      }
    }
    if (found.isEmpty) return [TextSpan(text: text, style: style)];
    found.sort((a, b) => a.start.compareTo(b.start));
    final palette = context.palette;
    final spans = <InlineSpan>[];
    var at = 0;
    for (final name in found) {
      if (name.start > at) {
        spans.add(TextSpan(text: text.substring(at, name.start), style: style));
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () => onLink(name.link);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: text.substring(name.start, name.end),
          recognizer: recognizer,
          mouseCursor: SystemMouseCursors.click,
          semanticsLabel: text.substring(name.start, name.end),
          style: style.copyWith(
            decoration: TextDecoration.underline,
            decorationColor: palette.textTertiary,
          ),
        ),
      );
      at = name.end;
    }
    if (at < text.length) {
      spans.add(TextSpan(text: text.substring(at), style: style));
    }
    return spans;
  }
}

/// A table or a block of code wider than the answer, scrolled sideways.
///
/// Shift and the wheel, and a trackpad's swipe, scroll it. The plain wheel
/// stays with the answer's own list and a mouse drag with its text, so
/// neither is taken here. On a desktop a thin scrollbar shows while the
/// pointer is over it, for a mouse to drag.
///
/// A [padding] scrolls with what is inside it, but its left side stays: the
/// writing goes under it rather than into it.
class _SideScroll extends StatefulWidget {
  const _SideScroll({this.scrollKey, this.padding, required this.child});

  final Key? scrollKey;
  final EdgeInsets? padding;
  final Widget child;

  @override
  State<_SideScroll> createState() => _SideScrollState();
}

class _SideScrollState extends State<_SideScroll> {
  final _controller = ScrollController();
  bool _hovered = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final padding = widget.padding;
    final scrolling = SingleChildScrollView(
      key: widget.scrollKey,
      controller: _controller,
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: widget.child,
    );
    final scroll = padding == null
        ? scrolling
        : ClipRect(clipper: _PastLeftPadding(padding.left), child: scrolling);
    if (!AppPlatform.hasPointer) return scroll;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ScrollbarTheme(
          data: ScrollbarTheme.of(
            context,
          ).copyWith(mainAxisMargin: 10, crossAxisMargin: 3),
          child: Scrollbar(
            controller: _controller,
            thumbVisibility: _hovered,
            child: scroll,
          ),
        ),
      ),
    );
  }
}

/// What shows of a padded scroll view: all of it but its left padding.
class _PastLeftPadding extends CustomClipper<Rect> {
  const _PastLeftPadding(this.left);

  final double left;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(left, 0, size.width, size.height);

  @override
  bool shouldReclip(_PastLeftPadding oldClipper) => oldClipper.left != left;
}
