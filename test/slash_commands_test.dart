import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/editor/slash_commands.dart';

void main() {
  group('slash command invocation', () {
    test('starts only at the beginning of the current line', () {
      final first = slashCommandInvocation(
        const TextEditingValue(
          text: '/table',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );
      expect(first?.range, const TextRange(start: 0, end: 6));
      expect(first?.query, 'table');

      final second = slashCommandInvocation(
        const TextEditingValue(
          text: 'above\n/todo',
          selection: TextSelection.collapsed(offset: 11),
        ),
      );
      expect(second?.range, const TextRange(start: 6, end: 11));
      expect(second?.query, 'todo');
    });

    // KAPY-216: a list item's first character counts as a line's.
    test('starts first in a list item, plain or in Markdown', () {
      for (final (text, start) in [
        ('☐ /', 2),
        ('- [ ] /ta', 6),
        ('above\n  • /', 10),
        ('3. /h', 3),
        ('* [x] /', 6),
      ]) {
        final found = slashCommandInvocation(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ),
        );
        expect(found?.range.start, start, reason: text);
        expect(found?.range.end, text.length, reason: text);
      }
      expect(slashListItemStart('above\n  • /', 10), 8);
      for (final text in ['☐ a/', '☐ 10 /', 'x - /', '-/']) {
        expect(
          slashCommandInvocation(
            TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            ),
          ),
          isNull,
          reason: text,
        );
      }
    });

    test('does not claim division, URLs, or a moved caret', () {
      for (final value in [
        const TextEditingValue(
          text: '10 / 2',
          selection: TextSelection.collapsed(offset: 7),
        ),
        const TextEditingValue(
          text: 'https://example.com',
          selection: TextSelection.collapsed(offset: 19),
        ),
        const TextEditingValue(
          text: '/table later',
          selection: TextSelection.collapsed(offset: 6),
        ),
        const TextEditingValue(
          text: '/table',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
        ),
      ]) {
        expect(slashCommandInvocation(value), isNull, reason: value.text);
      }
    });
  });

  // KAPY-216: the rows picked are the rows under the header.
  test('table template makes the rows picked under its header', () {
    expect(
      markdownTableTemplate(rows: 2, columns: 3),
      '|  |  |  |\n'
      '| --- | --- | --- |\n'
      '|  |  |  |\n'
      '|  |  |  |',
    );
  });

  test('block insertion keeps surrounding prose on its own lines', () {
    final result = replaceWithSlashCommandBlock(
      const TextEditingValue(
        text: 'beforeafter',
        selection: TextSelection.collapsed(offset: 6),
      ),
      const TextRange.collapsed(6),
      '```\n\n```',
      selectionInBlock: const TextSelection.collapsed(offset: 4),
    );

    expect(result.text, 'before\n```\n\n```\nafter');
    expect(result.selection, const TextSelection.collapsed(offset: 11));
  });
}
