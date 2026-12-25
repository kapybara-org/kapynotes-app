import 'dart:math';

import 'package:dart_markdown/dart_markdown.dart' as md;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/note_actions.dart';
import 'package:kapy_notes/paste/clipboard_snapshot.dart';
import 'package:kapy_notes/paste/markdown_text.dart';
import 'package:kapy_notes/paste/paste_converter.dart';
import 'package:kapy_notes/paste/paste_writers.dart';
import 'package:kapy_notes/ui/editor/markdown_syntax.dart';

/// A syntax that never matches, so the parser reads text as it does once it
/// has any syntax of its own.
class _Nothing extends md.InlineSyntax {
  _Nothing() : super(RegExp('(?!)'));

  @override
  md.InlineObject? parse(md.InlineParser parser, Match match) => null;
}

String _withSpans(String text) => md.Markdown(
  extensions: [PlainStrongSyntax(), TextBeforeStrongSyntax()],
).parse(text).toHtml();

String _parserAlone(String text) =>
    md.Markdown(extensions: [_Nothing()]).parse(text).toHtml();

/// 100,000 characters on one line, 10,000 bold words among them.
final _boldLine = () {
  final line = StringBuffer();
  for (var i = 0; i < 10000; i++) {
    line.write(i.isEven ? '**w${i % 100}**, ' : '**${i % 100}**, ');
  }
  while (line.length < 100000) {
    line.write('and more ');
  }
  return line.toString().substring(0, 100000);
}();

/// The fastest of three reads, in milliseconds. A busy runner only ever adds
/// time: GitHub's Linux runner took 1,317 ms over a read capy-dock does in a
/// fraction of that (KAP-851), and the fastest read is the one it slowed
/// least.
int _milliseconds(void Function() read) {
  var fastest = 1 << 62;
  for (var run = 0; run < 3; run++) {
    final watch = Stopwatch()..start();
    read();
    fastest = min(fastest, watch.elapsedMilliseconds);
  }
  printOnFailure('fastest of 3 reads: $fastest ms');
  return fastest;
}

/// Well above a busy runner's slowest read and well below the 10 to 20
/// seconds KAP-711 took.
const _limit = 3000;

void main() {
  // KAP-711: the parser placed every piece of a line by counting from the
  // line's start, and searched a stack of every **, so such a line took 10 to
  // 20 seconds to read.
  group('a long line packed with bold words', () {
    test('is close to 100,000 characters and 10,000 spans', () {
      expect(_boldLine.length, 100000);
      expect(RegExp(r'\*\*[^*]+\*\*').allMatches(_boldLine).length, 10000);
    });

    test('pastes fast, as written', () {
      final snapshot = ClipboardSnapshot(text: _boldLine);
      convertPaste(ClipboardSnapshot(text: _boldLine.substring(0, 20000)));
      late PasteConversion pasted;
      final took = _milliseconds(() => pasted = convertPaste(snapshot));
      expect(pasted.kind, PasteKind.markdown);
      expect(pasted.output.text, _boldLine);
      expect(took, lessThan(_limit));
    });

    test('reads fast into the plain format, every bold word kept', () {
      noteTextOf(_boldLine.substring(0, 20000), markdownNote: false);
      late ({String text, List<dynamic> formats}) read;
      final took = _milliseconds(
        () => read = noteTextOf(_boldLine, markdownNote: false),
      );
      expect(read.text, _boldLine.replaceAll('**', ''));
      expect(read.formats, hasLength(10000));
      expect(took, lessThan(_limit));
    });

    test("reads fast as a note's own markdown", () {
      readNoteMarkdown(_boldLine.substring(0, 20000));
      late String written;
      final took = _milliseconds(
        () => written = writeMarkdownPaste(readNoteMarkdown(_boldLine)).text,
      );
      expect(written, _boldLine);
      expect(took, lessThan(_limit));
    });

    test('is styled fast in the editor', () {
      MarkdownAnalyzer.analyzeWhole(_boldLine.substring(0, 20000));
      late MarkdownAnalysis analysis;
      final took = _milliseconds(
        () => analysis = MarkdownAnalyzer().analyze(_boldLine),
      );
      expect(
        analysis.spans.where((span) => span.style == MarkdownStyle.strong),
        hasLength(10000),
      );
      expect(took, lessThan(_limit));
    });
  });

  group('a bold span read whole reads as the parser reads it', () {
    test('in lines people write', () {
      for (final line in [
        '**Note:** call the bank before 5',
        'Pay **rent** and **electricity** by Friday',
        '**Total**: ₹4,500',
        '- [ ] **Buy** milk and __bread__',
        '> **Tip:** press __Ctrl__+K',
        'Meeting with **Asha** (**Mon**, 10 am)',
        '**café** and **नमस्ते** and **日本**',
        '[**Docs**](https://example.com) and **more**',
        '**see** the [docs](https://example.com)',
        'Mail **Asha** at asha@example.com',
        '`**code**` then **bold**',
        r'$**x**$ costs **$5**',
        '**a** ~~**b**~~ **c**',
        'Line one **bold**\nline two **bold** too',
      ]) {
        expect(_withSpans(line), _parserAlone(line), reason: line);
      }
    });

    test('in lines that stay as they are written', () {
      for (final line in [
        '2**3 = 8',
        'a**b**c',
        '**bold**text',
        '***both***',
        '**not closed',
        '__init__ and __main__',
        'snake_case and __x__',
        '__a__.b@c.de',
        '__a x1__+x@y.co',
        'www.**a**.com',
        '**www.a.com**',
        'x **see www.ab.cd** y',
        '**[__**__@**w**]()',
        '**a** then *stray',
        '*[_**_+**d**]()',
        '__é__[*__*_本__]()',
        r'**a\*b**',
      ]) {
        expect(_withSpans(line), _parserAlone(line), reason: line);
      }
    });

    test('in random lines', () {
      const pieces = [
        'word',
        'a',
        '42',
        'café',
        '日本',
        ' ',
        ' ',
        '  ',
        '\n',
        '**',
        '__',
        '*',
        '_',
        '***',
        '~~',
        '[',
        ']',
        '](https://a.b)',
        '(',
        ')',
        '`',
        r'$',
        r'\',
        '<b>',
        'www.a.com',
        'x@y.co',
        ':',
        '!',
        '|',
        '- ',
        '> ',
        '&amp;',
        ',',
        '.',
        '-',
        '+',
      ];
      final random = Random(711);
      for (var i = 0; i < 3000; i++) {
        final line = StringBuffer();
        for (var j = random.nextInt(30); j >= 0; j--) {
          if (random.nextInt(3) == 0) {
            final marker = random.nextBool() ? '**' : '__';
            line.write('$marker${pieces[random.nextInt(5)]}$marker');
          } else {
            line.write(pieces[random.nextInt(pieces.length)]);
          }
        }
        final text = line.toString();
        expect(_withSpans(text), _parserAlone(text), reason: text);
      }
    });
  });
}
