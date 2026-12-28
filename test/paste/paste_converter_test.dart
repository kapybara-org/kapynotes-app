import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/paste/clipboard_snapshot.dart';
import 'package:kapy_notes/paste/paste_converter.dart';

void main() {
  test('code a code editor copied is code, in its language', () {
    const snapshot = ClipboardSnapshot(
      text: '\n\nfinal x = 1;\n  y();\n',
      html: '<div style="color:#ccc">final x</div>',
      vscode: '{"mode":"dart"}',
    );
    final conversion = convertPaste(snapshot);
    expect(conversion.kind, PasteKind.code);
    expect(conversion.output.text, '```dart\nfinal x = 1;\n  y();\n```');
  });

  test('monospace HTML with nothing else to say is code', () {
    final conversion = convertPaste(
      const ClipboardSnapshot(
        text: 'final x = 1;',
        html:
            '<div style="font-family:Menlo, monospace;color:#333">'
            '<span style="color:#a00">final</span> x = 1;</div>',
      ),
    );
    expect(conversion.kind, PasteKind.code);
    expect(conversion.output.text, '```\nfinal x = 1;\n```');
  });

  test('HTML that carries structure wins over its words', () {
    const snapshot = ClipboardSnapshot(
      text: 'Title\nItem',
      html: '<h1>Title</h1><ul><li>Item</li></ul>',
    );
    final conversion = convertPaste(snapshot);
    expect(conversion.kind, PasteKind.html);
    expect(conversion.output.text, '# Title\n\n- Item');
  });

  test(
    'lists side by side in HTML paste tight, unless a line kept them apart',
    () {
      expect(
        convertPaste(
          const ClipboardSnapshot(
            text: 'one\ntwo',
            html: '<ul><li>one</li></ul><ol><li>two</li></ol>',
          ),
        ).output.text,
        '- one\n1. two',
      );
      expect(
        convertPaste(
          const ClipboardSnapshot(
            text: 'one\n\ntwo',
            html: '<ul><li>one</li></ul><div><br></div><ol><li>two</li></ol>',
          ),
        ).output.text,
        '- one\n\n1. two',
      );
    },
  );

  test('HTML that only wraps the words loses to them', () {
    final conversion = convertPaste(
      const ClipboardSnapshot(
        text: 'Plain words',
        html:
            '<meta charset="utf-8">'
            '<span style="color:black">Plain words</span>',
      ),
    );
    expect(conversion.kind, PasteKind.text);
    expect(conversion.output.text, 'Plain words');
  });

  test("an AI's copy-button markdown beats the HTML drawn from it", () {
    const text =
        '# Plan\n\n- **one**\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |';
    final conversion = convertPaste(
      const ClipboardSnapshot(
        text: text,
        html:
            '<h1>Plan</h1><ul><li><strong>one</strong></li><li>two</li></ul>'
            '<table><tr><th>a</th><th>b</th></tr>'
            '<tr><td>1</td><td>2</td></tr></table>',
      ),
    );
    expect(conversion.kind, PasteKind.markdown);
    expect(conversion.output.text, text);
  });

  test("a selection's words lose to its HTML, which says more", () {
    final conversion = convertPaste(
      const ClipboardSnapshot(
        text: 'Plan\none\ntwo',
        html: '<h1>Plan</h1><ul><li><strong>one</strong></li><li>two</li></ul>',
      ),
    );
    expect(conversion.kind, PasteKind.html);
    expect(conversion.output.text, '# Plan\n\n- **one**\n- two');
  });

  test('HTML with pictures keeps them, even beside markdown', () {
    final conversion = convertPaste(
      const ClipboardSnapshot(
        text: '# Plan\n\n- **one**\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |',
        html:
            '<h1>Plan</h1><p><img src="https://e.com/p.png" alt="p"></p>'
            '<ul><li><strong>one</strong></li><li>two</li></ul>',
      ),
    );
    expect(conversion.kind, PasteKind.html);
    expect(conversion.output.images, hasLength(1));
  });

  test('rich text is read when there is no HTML', () {
    final conversion = convertPaste(
      const ClipboardSnapshot(
        text: 'Big\nsmall',
        rtfHtml: '<h1>Big</h1><p>small</p>',
      ),
    );
    expect(conversion.kind, PasteKind.rtf);
    expect(conversion.output.text, '# Big\n\nsmall');
  });

  test('an empty clipboard pastes nothing', () {
    expect(convertPaste(const ClipboardSnapshot()).kind, PasteKind.nothing);
    expect(
      convertPaste(const ClipboardSnapshot(text: '  \n')).kind,
      PasteKind.nothing,
    );
  });

  test('a big paste is read off the UI isolate, to the same result', () async {
    final items = [
      for (var i = 0; i < 1000; i++) '<li>item <b>$i</b> of a long list</li>',
    ];
    final snapshot = ClipboardSnapshot(
      text: 'item',
      html: '<ul>${items.join()}</ul>',
    );
    expect(snapshot.html!.length, greaterThan(16 * 1024));
    final background = await convertPasteInBackground(snapshot);
    final direct = convertPaste(snapshot);
    expect(background.kind, PasteKind.html);
    expect(background.output.text, direct.output.text);
  });

  group('one preformatted block written in markdown (KAP-1030)', () {
    // What Chrome on Linux put on the clipboard for a raw .md page.
    const page =
        '# Trip budget\n\nFlights and hotels for **March**.\n\n'
        '- [ ] Book tickets\n- [x] Ask Priya about dates';
    String pre(String text) =>
        '<pre style="overflow-wrap: break-word; white-space: pre-wrap;">'
        '${text.replaceAll('&', '&amp;').replaceAll('<', '&lt;')}</pre>';

    test('stays a code block, and offers the words formatted as a plain '
        'text field gives them', () {
      final conversion = convertPaste(
        ClipboardSnapshot(text: page, html: pre(page)),
      );
      expect(conversion.output.text, '```\n$page\n```');
      final choice = conversion.choice!;
      expect(identical(conversion.output, choice.code), isTrue);
      expect(
        choice.formatted.text,
        convertPaste(const ClipboardSnapshot(text: page)).output.text,
      );
    });

    test('from a page whose address is a .md file, goes in formatted', () {
      for (final address in [
        'https://raw.githubusercontent.com/kapy/notes/main/README.md',
        'http://127.0.0.1:31142/trip.MD?plain=1',
        'file:///home/sanjay/notes/trip.markdown',
      ]) {
        final conversion = convertPaste(
          ClipboardSnapshot(text: page, html: pre(page), sourceUrl: address),
        );
        expect(conversion.kind, PasteKind.markdown, reason: address);
        expect(
          identical(conversion.output, conversion.choice!.formatted),
          isTrue,
        );
        expect(conversion.choice!.code.text, '```\n$page\n```');
      }
    });

    test('any other page keeps it as code', () {
      for (final address in [
        'https://example.com/notes',
        'https://example.com/trip.md.html',
        'https://example.com/?file=trip.md',
        'not an address',
      ]) {
        final conversion = convertPaste(
          ClipboardSnapshot(text: page, html: pre(page), sourceUrl: address),
        );
        expect(conversion.output.text, '```\n$page\n```', reason: address);
      }
    });

    test('code that does not read as markdown has nothing to offer', () {
      const script = 'cd ~/notes\ngit pull\nflutter test';
      final conversion = convertPaste(
        ClipboardSnapshot(
          text: script,
          html: pre(script),
          sourceUrl: 'https://example.com/run.md',
        ),
      );
      expect(conversion.output.text, '```\n$script\n```');
      expect(conversion.choice, isNull);
    });

    test('a page with more than one block, or other words, is read as '
        'before', () {
      const text = 'Before we go:\n- [ ] Book tickets\n- [ ] Pack bags';
      final conversion = convertPaste(
        const ClipboardSnapshot(
          text: text,
          html:
              '<p>Before we go:</p><pre>- [ ] Book tickets\n- [ ] Pack bags</pre>',
        ),
      );
      expect(conversion.choice, isNull);
    });

    test('a highlighted block from a rendered README.md page stays code, '
        'its # comments no headings', () {
      // GitHub's page for a README: a .md address, but HTML that draws the
      // file, and a shell block in it highlighted as shell.
      const script =
          '# Install the tools\nbrew install flutter\n\n'
          '# Then run the tests\nflutter test';
      final conversion = convertPaste(
        ClipboardSnapshot(
          text: script,
          html:
              '<div class="highlight highlight-source-shell">${pre(script)}'
              '</div>',
          sourceUrl: 'https://github.com/kapy/notes/blob/main/README.md',
        ),
      );
      expect(conversion.kind, isNot(PasteKind.markdown));
      expect(conversion.output.text, startsWith('```'));
      expect(conversion.output.text, contains('# Install the tools'));
    });

    test('a plain block from a rendered README.md page stays code too', () {
      // GitHub draws a fenced block with no language as <pre><code>; a
      // browser shows a raw .md file as a bare <pre>.
      const block = '# Notes\n\n- [ ] Book tickets';
      final conversion = convertPaste(
        const ClipboardSnapshot(
          text: block,
          html: '<pre class="notranslate"><code>$block</code></pre>',
          sourceUrl: 'https://github.com/kapy/notes/blob/main/README.md',
        ),
      );
      expect(conversion.kind, isNot(PasteKind.markdown));
      expect(conversion.output.text, startsWith('```'));
      expect(conversion.choice, isNotNull, reason: 'Format it is offered');
    });

    test('code copied from an editor offers the same', () {
      final conversion = convertPaste(
        const ClipboardSnapshot(
          text: page,
          html: '<div style="color:#ccc">x</div>',
          vscode: '{"mode":"markdown"}',
        ),
      );
      expect(conversion.kind, PasteKind.code);
      expect(conversion.choice, isNotNull);
    });
  });
}
