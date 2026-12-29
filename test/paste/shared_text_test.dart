import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/share_inbox.dart';
import 'package:kapy_notes/paste/clipboard_snapshot.dart';
import 'package:kapy_notes/paste/paste_converter.dart';
import 'package:kapy_notes/paste/shared_text.dart';

/// What words other apps share become in a note: read as a paste is, a
/// link alone as one line named by its page's title, and nothing fetched.

SharedWords _read(
  String? text, {
  String? html,
  String? subject,
  List<String> links = const [],
  bool markdown = true,
}) => sharedWordsOf([
  SharedText(text: text, html: html, subject: subject, links: links),
], markdown: markdown)!;

void main() {
  group('a link shared on its own', () {
    test('is one line named by the title the app gave', () {
      // Chrome on Android: the address as the text, the title as the subject.
      final shared = _read(
        'https://example.com/bread',
        subject: 'The best bread you will bake',
      );
      expect(
        shared.words,
        '[The best bread you will bake](https://example.com/bread)',
      );
      expect(shared.name, 'The best bread you will bake');
      expect(shared.address, 'https://example.com/bread');
      expect(
        shared.newNote,
        'The best bread you will bake\nhttps://example.com/bread',
      );
    });

    test('is its address where the app gave no title', () {
      final shared = _read(null, links: ['https://example.com/a?b=1']);
      expect(shared.words, 'https://example.com/a?b=1');
      expect(shared.name, 'https://example.com/a?b=1');
      expect(shared.newNote, 'https://example.com/a?b=1');
    });

    test('takes its title from the words shared beside it, as Safari '
        'shares a page', () {
      final shared = _read(
        'Bread (and butter) [part 2]',
        links: ['https://example.com/bread_(2)'],
      );
      expect(
        shared.words,
        r'[Bread (and butter) \[part 2\]](<https://example.com/bread_(2)>)',
      );
    });

    test('takes the title the app wrote around the address', () {
      final shared = _read(
        'Bread recipe - https://example.com/bread',
        subject: 'Bread recipe',
      );
      expect(shared.words, '[Bread recipe](https://example.com/bread)');
      for (final dash in ['\u2013', '\u2014']) {
        expect(
          _read(
            'Bread recipe $dash https://example.com/bread',
            subject: 'Bread recipe',
          ).words,
          '[Bread recipe](https://example.com/bread)',
        );
      }
    });

    test('in a note without markdown is the title, then the address', () {
      final shared = _read(
        'https://example.com/bread',
        subject: 'Bread',
        markdown: false,
      );
      expect(shared.words, 'Bread – https://example.com/bread');
    });

    test('keeps marks in its title from drawing', () {
      final shared = _read(
        'https://example.com',
        subject: '*Not* _italic_ `code`',
      );
      expect(
        shared.words,
        r'[\*Not\* \_italic\_ \`code\`](https://example.com)',
      );
    });
  });

  group('text', () {
    test('goes in as pasting it would', () {
      const text = 'Shopping\n\n1. Eggs\n2. Milk\n\n- [ ] Call mum';
      expect(
        _read(text).words,
        convertPaste(const ClipboardSnapshot(text: text)).output.text,
      );
    });

    test('with words around an address stays words', () {
      final shared = _read('Look at this https://example.com/x, it is good');
      expect(shared.words, 'Look at this https://example.com/x, it is good');
      expect(shared.address, isNull);
    });

    test('rich text keeps its headings, lists, checklists and links, as a '
        'paste of it does', () {
      const html =
          '<h2>Trip</h2><ul><li>Tickets</li><li><a href="https://example.com/'
          'hotel">Hotel</a></li></ul><ul><li><input type="checkbox" checked>'
          'Pack</li></ul><p>See you</p>';
      const text = 'Trip\nTickets\nHotel\nPack\nSee you';
      final shared = _read(text, html: html);
      expect(
        shared.words,
        convertPaste(
          const ClipboardSnapshot(text: text, html: html),
        ).output.withoutPictures().text.trim(),
      );
      expect(shared.words, contains('## Trip'));
      expect(shared.words, contains('[Hotel](https://example.com/hotel)'));
      expect(shared.words, contains('[x] Pack'));
      expect(shared.name, 'Trip');
      expect(shared.newNote, startsWith('Trip\n'));
    });

    test('leaves out the pictures rich text points at: nothing is fetched', () {
      final shared = _read(
        'Cake',
        html:
            '<h1>Cake</h1><img src="https://example.com/cake.jpg">'
            '<p>Tasty <b>and</b> easy</p>',
      );
      expect(shared.words, isNot(contains('\uFFFC')));
      expect(shared.words, isNot(contains('cake.jpg')));
      expect(shared.words, contains('**and**'));
    });

    test('in a note without markdown is its plain words', () {
      final shared = _read(
        'Trip\nTickets',
        html: '<h2>Trip</h2><ul><li>Tickets</li></ul>',
        markdown: false,
      );
      expect(shared.words, 'Trip\nTickets');
    });

    test(
      'rich text alone gives its plain words to a note without markdown',
      () {
        final shared = _read(
          null,
          html: '<p>One</p><p>Two</p>',
          markdown: false,
        );
        expect(shared.words, contains('One'));
        expect(shared.words, contains('Two'));
      },
    );

    test('with links shared beside it has them after it, once', () {
      final shared = _read(
        'Read this: https://example.com/a',
        links: ['https://example.com/a', 'https://example.com/b'],
      );
      expect(
        shared.words,
        'Read this: https://example.com/a\nhttps://example.com/b',
      );
    });

    test('loses the blank lines and line ends a note doesn\'t keep', () {
      final shared = _read('\r\n\r\nFirst\r\nSecond\uFFFC\r\n\r\n');
      expect(shared.words, 'First\nSecond');
    });

    test('new, is named by its first line of plain words', () {
      final shared = _read('Call the plumber\nTuesday');
      expect(shared.newNote, 'Call the plumber\nTuesday');
      expect(shared.name, 'Call the plumber');
    });

    test('new, opening with anything but plain words, is under the blank '
        'note\'s name, as a paste into it is', () {
      for (final text in [
        '- Eggs\n- Milk',
        '> A quote',
        '**Bold** start',
        '| a | b |\n| - | - |\n| 1 | 2 |',
        '${'Long ' * 30}line',
      ]) {
        expect(_read(text).newNote, startsWith('New Note\n'), reason: text);
      }
    });

    test('keeps emoji and right-to-left words whole, and its name too', () {
      const hebrew =
          'שלום עולם, זו רשימת קניות ארוכה מאוד שנמשכת והולכת עוד ועוד';
      final shared = _read('$hebrew 👩‍👩‍👧‍👦\nחלב');
      expect(shared.words, '$hebrew 👩‍👩‍👧‍👦\nחלב');
      expect(shared.name, '$hebrew…');
      final family = _read('👩‍👩‍👧‍👦' * 80);
      expect(family.name.characters.first, '👩‍👩‍👧‍👦');
      expect(family.name.characters.length, SharedWords.nameMax);
    });

    test('is named by its first words, cut at a space', () {
      final shared = _read(
        'This domain is for use in documentation examples without needing '
        'permission. This is not a service.',
      );
      expect(
        shared.name,
        'This domain is for use in documentation examples without…',
      );
      expect(shared.name.characters.length, lessThan(SharedWords.nameMax));
    });

    test('is named without the quote marks around a quote', () {
      expect(_read('"domain"').name, 'domain');
      expect(_read('“Less is more” – Mies').name, '“Less is more” – Mies');
      expect(_read('«Bonjour»').name, 'Bonjour');
      expect(_read('"Yes" or "no"').name, '"Yes" or "no"');
    });

    test('names a share of only marks as shared text', () {
      expect(_read('---').name, 'Shared text');
    });
  });

  test('several shares go one after the other, named by the first', () {
    final shared = sharedWordsOf(const [
      SharedText(text: 'First'),
      SharedText(links: ['https://example.com'], subject: 'Example'),
    ], markdown: true)!;
    expect(shared.words, 'First\n[Example](https://example.com)');
    expect(shared.name, 'First');
    expect(shared.address, isNull);
  });

  test('nothing with words is nothing', () {
    expect(sharedWordsOf(const [], markdown: true), isNull);
    expect(
      sharedWordsOf(const [
        SharedText(html: '<img src="x.png">'),
      ], markdown: true),
      isNull,
    );
  });

  test(
    'a whole long article is read away from the screen, all of it',
    () async {
      final paragraph = 'A long paragraph of an article, with words. ' * 20;
      final article = [
        for (var i = 0; i < 400; i++) '## Part $i\n\n$paragraph',
      ].join('\n\n');
      expect(article.length, greaterThan(300000));
      final shared = (await readSharedWords([
        SharedText(text: article),
      ], markdown: true))!;
      expect(shared.words, contains('## Part 399'));
      expect(shared.name, 'Part 0');
    },
  );

  test('joined, words go in order, named by the first', () {
    final one = _read('One');
    final two = _read('Two');
    expect(SharedWords.join([]), isNull);
    expect(SharedWords.join([one]), same(one));
    final both = SharedWords.join([one, two])!;
    expect(both.words, 'One\nTwo');
    expect(both.name, 'One');
  });
}
