import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/ui/notes_list.dart';

Note _note(String body) => Note(
  id: 'note-1',
  body: body,
  createdAt: DateTime(2026, 12, 16),
  updatedAt: DateTime(2026, 12, 16),
);

// KAP-893: a note nobody named is called by its first line of words, only
// where its name shows.
void main() {
  group("a note's name", () {
    test('is the first line of words under a title still New Note', () {
      final note = _note('${Note.untitled}\nGroceries for Sunday\nmilk');
      expect(note.name, 'Groceries for Sunday');
      expect(note.nameLine, 1);
      expect(note.title, Note.untitled, reason: 'the title stays as written');
      expect(note.body, startsWith(Note.untitled), reason: 'nothing stored');
    });

    test('is New Note while nothing is under it', () {
      expect(_note(Note.blankBody).name, Note.untitled);
      expect(_note(Note.untitled).name, Note.untitled);
      expect(_note('${Note.untitled}\n\n  \n').name, Note.untitled);
      expect(_note(Note.blankBody).nameLine, isNull);
    });

    test('is the title of a note someone named', () {
      final note = _note('Pricing ideas\nTiers');
      expect(note.name, 'Pricing ideas');
      expect(note.nameLine, isNull);
      expect(
        _note('${Note.untitled} for Friday\nAgenda').name,
        '${Note.untitled} for Friday',
      );
    });

    test('takes the words of a line, past marks, pictures and rules', () {
      const picture = NoteAttachmentRef.placeholder;
      expect(_note('${Note.untitled}\n## Trip plan').name, 'Trip plan');
      expect(
        _note('${Note.untitled}\n- [ ] Book tickets').name,
        'Book tickets',
      );
      expect(
        _note('${Note.untitled}\n$picture\nAfter the photo').name,
        'After the photo',
      );
      expect(_note('${Note.untitled}\n---\n```\nlet x\n```').name, 'let x');
      final note = _note('${Note.untitled}\n$picture\n\nAfter the photo');
      expect(note.nameLine, 3);
    });

    test('is cut as a title is', () {
      final long = 'word ' * 30;
      final name = _note('${Note.untitled}\n$long').name;
      expect(name, endsWith('…'));
      expect(name.length, lessThanOrEqualTo(Note.titleLimit + 1));
    });

    test('leaves the list the line under it', () {
      expect(
        NoteGlance.of(
          _note('${Note.untitled}\nGroceries for Sunday\nmilk'),
          null,
        ).line,
        'milk',
      );
      expect(
        NoteGlance.of(_note('${Note.untitled}\nGroceries'), null).line,
        isNull,
      );
      expect(NoteGlance.of(_note('Pricing ideas\nTiers'), null).line, 'Tiers');
    });
  });

  // KAP-894: the header shows the name, and Quick find never shows New Note.
  group("an untitled note's header and search line", () {
    test('the header shows its name, or New Note with nothing under it', () {
      expect(Note.untitledName('${Note.untitled}\n100\n250'), '100');
      expect(Note.untitledName(Note.untitled), Note.untitled);
      expect(Note.untitledName(Note.blankBody), Note.untitled);
      expect(Note.untitledName('Budget\n100'), isNull);
      expect(Note.untitledName('${Note.untitled} for Friday\nAgenda'), isNull);
    });

    test('the header name is cut as the name is', () {
      final long = 'word ' * 40;
      final note = _note('${Note.untitled}\n$long');
      expect(Note.untitledName(note.body), note.name);
    });

    test('a search line is never New Note', () {
      final note = _note('${Note.untitled}\n100\n250\n1.5 crore');
      expect(note.matchSnippet('crore'), '1.5 crore');
      expect(
        note.matchSnippet('100'),
        isNull,
        reason: 'its name already says 100 (KAP-897)',
      );
      expect(note.matchSnippet('250'), '250');
      expect(_note(Note.blankBody).matchSnippet('new note'), isNull);
    });

    test('is found by what it shows, not its hidden New Note', () {
      final crore = _note('${Note.untitled}\n100\n250\n1.5 crore');
      final lakh = _note(
        '${Note.untitled}\n5 lakh rupees\ntwo thousand rupees\nx = 4',
      );
      for (final note in [crore, lakh]) {
        expect(note.matches('note'), isFalse);
        expect(note.matches('new note'), isFalse);
        expect(note.matchSnippet('note'), isNull);
        expect(note.searchTexts, isNot(contains('new note')));
      }
      expect(crore.matches('crore'), isTrue);
      expect(lakh.matches('lakh'), isTrue);
      expect(lakh.matches('rupees 4'), isTrue);
      expect(
        _note('${Note.untitled}\nnote to self').matches('note'),
        isTrue,
        reason: 'a word it shows still finds it',
      );
    });

    test('an empty untitled note is still found by its New Note', () {
      for (final body in [
        Note.untitled,
        Note.blankBody,
        '${Note.untitled}\n\n',
      ]) {
        expect(_note(body).matches('new note'), isTrue, reason: body);
        expect(_note(body).matches('note'), isTrue, reason: body);
      }
    });

    test('a line that reads as the name is not said again under it', () {
      expect(_note('Note to self\nmilk').matchSnippet('note'), isNull);
      expect(_note('5 lakh rupees').matchSnippet('lakh'), isNull);
      expect(_note('# Plans:\nfriday').matchSnippet('plans'), isNull);
      expect(
        _note('Rent\nrent is due friday').matchSnippet('rent'),
        'rent is due friday',
        reason: 'a line that says more still shows',
      );
      final long = 'word ' * 40;
      expect(
        _note('$long\nmilk').matchSnippet('word'),
        long.trim(),
        reason: 'a name cut short is not the whole line',
      );
    });
  });

  // KAP-1030: a pasted code block made notes called "```".
  group('a note that opens with code', () {
    test('is named by its first line of code, without the fence', () {
      for (final fence in ['```', '```dart', '~~~', '  ```text']) {
        final note = _note('$fence\nflutter pub get\nflutter run\n```');
        expect(note.title, 'flutter pub get', reason: fence);
        expect(note.name, 'flutter pub get', reason: fence);
        expect(note.titleLine, 1, reason: fence);
        expect(note.body, startsWith(fence), reason: 'nothing rewritten');
      }
      expect(_note('```\n\n```\nAfter').title, 'After');
      expect(_note('```\n```').title, Note.untitled);
      expect(_note('Setup\n```\nflutter run\n```').title, 'Setup');
    });

    test('lists its next line under that name, as code', () {
      final glance = NoteGlance.of(
        _note('```\nflutter pub get\n2 + 2\n```'),
        null,
      );
      expect(glance.line, '2 + 2');
    });

    test('is found under that name, and shows another line for it', () {
      final note = _note('```\nflutter pub get\nflutter run\n```');
      expect(note.matches('pub get'), isTrue);
      expect(note.matchSnippet('flutter'), 'flutter run');
    });
  });

  // KAP-1049: a note that opens with a quote, a to-do or a divider shows its
  // words, not the marks, wherever its name is read.
  group('a note that opens with a quote, a to-do or a divider', () {
    test('is named by its words, without the quote or the box', () {
      for (final (body, name) in [
        ('> Be kind, always\nfrom Gran', 'Be kind, always'),
        ('>> Nested quote', 'Nested quote'),
        ('  >Quoted close', 'Quoted close'),
        ('☐ Buy milk\nbread', 'Buy milk'),
        ('☑ Call the bank', 'Call the bank'),
        ('- [ ] Book tickets', 'Book tickets'),
        ('* [x] Pay rent', 'Pay rent'),
        ('> ☐ Quoted task', 'Quoted task'),
        ('> # Heading in a quote:', 'Heading in a quote'),
      ]) {
        final note = _note(body);
        expect(note.name, name, reason: body);
        expect(note.nameLine, isNull, reason: body);
        expect(note.body, body, reason: 'nothing rewritten');
        expect(note.title, isNot(name), reason: 'the title stays as written');
      }
    });

    test('leaves marks that make nothing alone', () {
      expect(_note('>').name, '>');
      expect(_note('☐').name, '☐');
      expect(_note('-[ ] no space').name, '-[ ] no space');
      expect(_note('A > B\nmore').name, 'A > B');
      expect(_note('Plan: ☐ later').name, 'Plan: ☐ later');
    });

    test('opening with a divider, is named by the words under it', () {
      for (final rule in ['---', '***', '___', '- - -', '  ----']) {
        final note = _note('$rule\nShopping\nmilk');
        expect(note.name, 'Shopping', reason: rule);
        expect(note.nameLine, 1, reason: rule);
        expect(note.title, rule.trim(), reason: 'the title stays as written');
        expect(NoteGlance.of(note, null).line, 'milk', reason: rule);
      }
      expect(_note('---\n\n> ☐ Quoted task').name, 'Quoted task');
      expect(_note('---\n---\nAfter two').name, 'After two');
    });

    test('holding only a divider, is named as an unnamed note is', () {
      for (final body in ['---', '***\n', '---\n\n---']) {
        expect(_note(body).name, Note.untitled, reason: body);
      }
      final drawing = Note(
        id: 'drawing-1',
        body: '---',
        createdAt: DateTime(2026, 12, 16),
        updatedAt: DateTime(2026, 12, 16),
        drawing: NoteDrawing.empty,
      );
      expect(drawing.name, Note.untitledDrawing);
    });

    test('is cut as a title is', () {
      final long = 'word ' * 30;
      final name = _note('> $long').name;
      expect(name, endsWith('…'));
      expect(name, isNot(startsWith('>')));
      expect(name.length, lessThanOrEqualTo(Note.titleLimit + 1));
    });

    test('is found by its words, and its line is not said again', () {
      final note = _note('> Be kind, always\nfrom Gran');
      expect(note.matches('be kind'), isTrue);
      expect(note.matchSnippet('kind'), isNull);
      expect(_note('☐ Buy milk\nmilk run').matchSnippet('milk'), 'milk run');
    });
  });
}
