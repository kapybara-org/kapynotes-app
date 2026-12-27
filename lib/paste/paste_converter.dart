import 'dart:isolate';

import 'clipboard_snapshot.dart';
import 'html_reader.dart';
import 'markdown_text.dart';
import 'paste_tree.dart';
import 'paste_writers.dart';

/// Which of the clipboard's representations a paste was read from.
enum PasteKind { code, html, rtf, markdown, text, nothing }

class PasteConversion {
  const PasteConversion(this.kind, this.output, {this.choice});

  final PasteKind kind;
  final PasteOutput output;

  /// The two ways one preformatted block written in markdown can go in, as
  /// a raw .md page or a README copied from an editor: [output] is one of
  /// them. Null for every other paste.
  final PasteChoice? choice;
}

/// One preformatted block whose words read as markdown: as the code block
/// it is, which is how it goes in unless the page it came from is a .md
/// file, or formatted as its words say, as the same words from a plain text
/// field would be.
///
/// Only offered, never guessed: a shell script's `#` comments and a diff's
/// dashes read as markdown too.
class PasteChoice {
  const PasteChoice({required this.code, required this.formatted});

  final PasteOutput code;
  final PasteOutput formatted;
}

/// Reads what the clipboard holds into the markdown that goes into a
/// markdown note.
///
/// The richest representation that says something wins, in this order:
/// code an editor copied (it is code, whatever its colours look like), HTML
/// that carries structure, rich text, plain text written in markdown, and
/// plain text. Two exceptions keep the obvious answer: the markdown an AI's
/// copy button writes beats the HTML it renders alongside, since it says
/// the same and is what the writer had; and HTML that is only a wrapper
/// around words loses to the words.
PasteConversion convertPaste(ClipboardSnapshot snapshot) {
  final text = snapshot.text == null ? null : cleanPastedText(snapshot.text!);
  final hasText = text != null && text.trim().isNotEmpty;

  if (snapshot.vscode != null && hasText) {
    return _code(
      snapshot,
      text,
      writeMarkdownPaste([
        PasteCode(_trimCode(text), language: snapshot.vscodeMode),
      ]),
    );
  }

  final baseUrl = Uri.tryParse(snapshot.sourceUrl ?? '');
  for (final (kind, markup) in [
    (PasteKind.html, snapshot.html),
    (PasteKind.rtf, snapshot.rtfHtml),
  ]) {
    if (markup == null || markup.trim().isEmpty) continue;
    final reader = HtmlPasteReader(
      baseUrl: baseUrl != null && baseUrl.hasScheme ? baseUrl : null,
      resources: snapshot.resources,
    );
    if (hasText && reader.readsAsCode(markup)) {
      return _code(
        snapshot,
        text,
        writeMarkdownPaste([PasteCode(_trimCode(text))]),
        drawn: _codeElement.hasMatch(markup),
      );
    }
    final blocks = reader.read(markup);
    if (blocks case [
      PasteCode(text: final code, :final language),
    ] when hasText && code.trim() == text.trim()) {
      return _code(
        snapshot,
        text,
        writeMarkdownPaste(blocks),
        kind: kind,
        drawn: language != null || _codeElement.hasMatch(markup),
      );
    }
    if (hasText && !_hasPictures(blocks) && _isMarkdownSource(text, blocks)) {
      break;
    }
    if (!hasText || _hasStructure(blocks)) {
      return PasteConversion(kind, writeMarkdownPaste(blocks));
    }
  }

  if (!hasText) {
    return const PasteConversion(PasteKind.nothing, PasteOutput(text: ''));
  }
  if (looksLikeMarkdown(text)) {
    return PasteConversion(PasteKind.markdown, normalizeMarkdownPaste(text));
  }
  return PasteConversion(PasteKind.text, PasteOutput(text: text));
}

/// [text], the clipboard's words, going in as the one code block [code]:
/// with the choice to format it when its words read as markdown, and
/// formatted at once when it is a .md file's own text, as a browser shows
/// a raw .md page.
///
/// A block the page [drawn] as code, highlighted or marked up as `<code>`,
/// is code a .md file holds, such as a README's shell block on GitHub's
/// page for it, rather than the file's text, so it stays code.
PasteConversion _code(
  ClipboardSnapshot snapshot,
  String text,
  PasteOutput code, {
  PasteKind kind = PasteKind.code,
  bool drawn = false,
}) {
  if (!looksLikeMarkdown(text)) return PasteConversion(kind, code);
  final choice = PasteChoice(
    code: code,
    formatted: normalizeMarkdownPaste(text),
  );
  return !drawn && _isMarkdownFile(snapshot.sourceUrl)
      ? PasteConversion(PasteKind.markdown, choice.formatted, choice: choice)
      : PasteConversion(kind, code, choice: choice);
}

final RegExp _codeElement = RegExp(r'<code[\s>]', caseSensitive: false);

/// Whether [address], the page a copy came from, is a markdown file.
bool _isMarkdownFile(String? address) {
  final path = Uri.tryParse(address ?? '')?.path.toLowerCase() ?? '';
  return path.endsWith('.md') || path.endsWith('.markdown');
}

/// [convertPaste] away from the UI isolate when the clipboard is big enough
/// for reading it to cost a frame.
Future<PasteConversion> convertPasteInBackground(ClipboardSnapshot snapshot) {
  final size =
      (snapshot.html?.length ?? 0) +
      (snapshot.rtfHtml?.length ?? 0) +
      (snapshot.text?.length ?? 0);
  if (size < _backgroundThreshold) {
    return Future.value(convertPaste(snapshot));
  }
  return Isolate.run(() => convertPaste(snapshot));
}

const _backgroundThreshold = 16 * 1024;

String _trimCode(String text) {
  var code = text;
  while (code.startsWith('\n')) {
    code = code.substring(1);
  }
  return code.trimRight();
}

bool _hasPictures(List<PasteBlock> blocks) => blocks.any(
  (block) => switch (block) {
    PasteParagraph(:final inlines) || PasteHeading(:final inlines) =>
      inlines.any((inline) => inline is PasteImageInline),
    PasteList(:final items) => items.any((item) => _hasPictures(item.blocks)),
    PasteQuote(:final blocks) => _hasPictures(blocks),
    PasteTable(:final rows) => rows.any(
      (row) =>
          row.any((cell) => cell.any((inline) => inline is PasteImageInline)),
    ),
    _ => false,
  },
);

/// Whether [text] is the markdown an AI's copy button writes beside what it
/// drew from it, rather than the drawing's own words, as a selection's text
/// is. Code and stars on the page are in both; only the source has the
/// marks markdown draws with, so it has more of them.
bool _isMarkdownSource(String text, List<PasteBlock> blocks) {
  if (!looksLikeMarkdown(text)) return false;
  return _marks(text) - _marks(writePlainPaste(blocks).text) >= 4;
}

int _marks(String text) {
  var count = 0;
  for (final unit in text.codeUnits) {
    if (unit == 0x23 || unit == 0x2A || unit == 0x60 || unit == 0x7C) count++;
  }
  return count;
}

/// Whether HTML said more than its words: anything but plain paragraphs.
bool _hasStructure(List<PasteBlock> blocks) => blocks.any(
  (block) => switch (block) {
    PasteParagraph(:final inlines) => inlines.any(
      (inline) => switch (inline) {
        PasteText(:final styles, :final href) =>
          styles.isNotEmpty || href != null,
        PasteBreak() => false,
        _ => true,
      },
    ),
    _ => true,
  },
);
