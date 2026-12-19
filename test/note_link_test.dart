import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/note_link.dart';

void main() {
  test('finds pasted web links and keeps their exact source text', () {
    const source =
        'Docs: https://example.com/a?q=1, www.kapy.app/help and '
        'kapy.app?from=note.';

    expect(findNoteLinks(source), [
      NoteLink(
        start: source.indexOf('https://'),
        end: source.indexOf('https://') + 'https://example.com/a?q=1'.length,
        text: 'https://example.com/a?q=1',
        uri: Uri.parse('https://example.com/a?q=1'),
      ),
      NoteLink(
        start: source.indexOf('www.'),
        end: source.indexOf('www.') + 'www.kapy.app/help'.length,
        text: 'www.kapy.app/help',
        uri: Uri.parse('https://www.kapy.app/help'),
      ),
      NoteLink(
        start: source.lastIndexOf('kapy.app'),
        end: source.lastIndexOf('kapy.app') + 'kapy.app?from=note'.length,
        text: 'kapy.app?from=note',
        uri: Uri.parse('https://kapy.app?from=note'),
      ),
    ]);
  });

  test('keeps balanced URL punctuation and trims sentence punctuation', () {
    const source =
        'See (https://example.com/topics_(new)), then https://example.com/x...';
    final links = findNoteLinks(source);

    expect(links.map((link) => link.text), [
      'https://example.com/topics_(new)',
      'https://example.com/x',
    ]);
  });

  test('leaves an emoji written straight after an address out of it '
      '(KAP-906)', () {
    const source =
        'Emoji tight \u{1F389}https://example.com\u{1F389} and '
        '<https://example.com>\u{1F525} done';
    final links = findNoteLinks(source);
    expect(links.map((link) => link.text), [
      'https://example.com',
      'https://example.com',
    ]);
    expect(links.first.start, source.indexOf('https://'));
    expect(links.first.end, source.indexOf('\u{1F389}', links.first.start));
    expect(links.first.uri, Uri.parse('https://example.com'));
  });

  test('trims a whole trailing emoji, with punctuation and brackets around '
      'it (KAP-906)', () {
    String found(String source) => findNoteLinks(source).single.text;

    expect(found('https://example.com/\u{1F389}'), 'https://example.com/');
    expect(found('www.example.com\u{1F389}\u{1F389}'), 'www.example.com');
    // Skin tone, a joined family, a flag, a heart with its emoji style, a
    // keycap and a pictograph drawn as text.
    expect(
      found('https://example.com/a\u{1F44D}\u{1F3FD}'),
      'https://example.com/a',
    );
    expect(
      found('https://example.com/a\u{1F468}\u200D\u{1F469}\u200D\u{1F467}'),
      'https://example.com/a',
    );
    expect(
      found('https://example.com/a\u{1F1EE}\u{1F1F3}'),
      'https://example.com/a',
    );
    expect(found('https://example.com/a\u2764\uFE0F'), 'https://example.com/a');
    expect(
      found('https://example.com/a1\uFE0F\u20E3'),
      'https://example.com/a',
    );
    expect(found('https://example.com/a\u2764'), 'https://example.com/a');
    // Mixed with sentence punctuation and a closing bracket, in any order.
    expect(found('https://example.com\u{1F389}.'), 'https://example.com');
    expect(found('https://example.com.\u{1F389}'), 'https://example.com');
    expect(found('(https://example.com/x\u{1F389})'), 'https://example.com/x');
    expect(
      found('(see https://example.com/wiki/A_(b).)'),
      'https://example.com/wiki/A_(b)',
    );
  });

  test('keeps an emoji inside an address, and other characters at its end '
      '(KAP-906)', () {
    String found(String source) => findNoteLinks(source).single.text;

    expect(
      found('https://example.com/\u{1F389}/x'),
      'https://example.com/\u{1F389}/x',
    );
    expect(
      found('https://example.com/a\u{1F389}b'),
      'https://example.com/a\u{1F389}b',
    );
    expect(
      found('https://example.com/\u{20BB7}'),
      'https://example.com/\u{20BB7}',
    );
    expect(
      found('https://example.com/caf\u00E9'),
      'https://example.com/caf\u00E9',
    );
    expect(found('https://example.com/1'), 'https://example.com/1');
    expect(
      findNoteLinks(
        'https://example.com/\u{1F389}',
        keepTrailingEmoji: true,
      ).single.text,
      'https://example.com/\u{1F389}',
    );
  });

  test(
    'does not turn email addresses or dotted identifiers into partial links',
    () {
      expect(findNoteLinks('Email hello@example.com'), isEmpty);
      expect(findNoteLinks('value_example.com'), isEmpty);
      expect(findNoteLinks('Compare budget.total next'), isEmpty);
      expect(findNoteLinks('https://'), isEmpty);
      expect(findNoteLinks('Open example.test'), hasLength(1));
    },
  );

  test('resolves a caret or partial selection to the whole link', () {
    const source = 'Open https://example.com/path here';
    final link = findNoteLinks(source).single;

    expect(
      noteLinkForSelection([
        link,
      ], TextSelection.collapsed(offset: source.indexOf('example'))),
      link,
    );
    expect(
      noteLinkForSelection(
        [link],
        TextSelection(
          baseOffset: source.indexOf('example'),
          extentOffset: source.indexOf('.com'),
        ),
      ),
      link,
    );
    expect(
      noteLinkForSelection(
        [link],
        TextSelection(
          baseOffset: source.indexOf('Open'),
          extentOffset: source.indexOf('.com'),
        ),
      ),
      isNull,
    );
  });
}
