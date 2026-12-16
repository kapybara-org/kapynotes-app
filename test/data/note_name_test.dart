import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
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
}
