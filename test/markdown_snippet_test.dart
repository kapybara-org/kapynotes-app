import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/notes_list.dart';

// KAP-902: a note's snippet showed its markdown as written, "**Bold bullet**
// item", where the note itself shows "Bold bullet item".

Note _note(String body) => Note(
  id: 'note-1',
  body: body,
  createdAt: DateTime(2026, 12, 18),
  updatedAt: DateTime(2026, 12, 18),
);

String? _line(String body) =>
    NoteGlance.of(_note(body), CalcEngine(ratesPerUsd: const {})).line;

void main() {
  group("a snippet leaves a line's inline markdown out", () {
    test('as Sanjay wrote it: a heading, then a bold bullet', () {
      expect(
        _line('Sprint\n## Sprint notes\n- **Bold bullet** item'),
        'Sprint notes',
      );
      expect(
        _line('## Sprint notes\n- **Bold bullet** item'),
        'Bold bullet item',
      );
    });

    test('bold, italic, struck-through, code and a link', () {
      for (final (written, shown) in [
        ('__Strong__ words', 'Strong words'),
        ('an *italic* word', 'an italic word'),
        ('an _italic_ word', 'an italic word'),
        ('***both*** at once', 'both at once'),
        ('~~gone~~ for good', 'gone for good'),
        ('run `flutter test` now', 'run flutter test now'),
        (
          'see [the plan](https://example.com/plan) first',
          'see the plan first',
        ),
        ('- [ ] call **Gunjan** back', 'call Gunjan back'),
        (
          'docs at <https://example.com/docs>',
          'docs at https://example.com/docs',
        ),
        ('write to <sam@example.com>', 'write to sam@example.com'),
        ('an <u>underlined</u> word', 'an underlined word'),
      ]) {
        expect(_line('Note\n$written'), shown, reason: written);
      }
    });

    test('keeps what pairs with nothing, as a sum does', () {
      for (final line in [
        'x * 2',
        'nightly * 7',
        '3*4',
        '2*3*4',
        '12 * 3 + 4 * 2',
        'rate * 2 * days',
        'snake_case_name',
        '**unclosed',
        r'$5 + $3',
      ]) {
        expect(_line('Note\n$line'), line, reason: line);
      }
      expect(_line('Note\nx **y** = 3 * 4'), 'x y = 3 * 4');
    });

    test("in Quick find's line for a match in the body", () {
      final note = _note('Sprint\n- **Bold bullet** item\nnightly * 7');
      expect(note.matchSnippet('bold'), 'Bold bullet item');
      expect(note.matchSnippet('nightly'), 'nightly * 7');
    });

    test("never as a line that reads as an untitled note's name", () {
      final note = _note('New Note\n**5 lakh** rupees');
      expect(note.matchSnippet('lakh'), isNull);
    });
  });
}
