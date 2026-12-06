import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';

Note noteWith({
  required String body,
  List<NoteAttachmentRef> attachments = const [],
}) => Note(
  id: 'note-1',
  body: body,
  attachments: attachments,
  createdAt: DateTime.utc(2026, 9, 13),
  updatedAt: DateTime.utc(2026, 9, 13),
);

void main() {
  test('global terms can span a title and a deeply nested note line', () {
    final note = noteWith(
      body:
          '# Launch plan\n- Website\n  - Accessibility\n    - Check contrast tokens',
    );

    expect(note.matches('launch contrast'), isTrue);
    expect(note.matchSnippet('launch contrast'), 'Check contrast tokens');
    expect(note.matches('launch missing'), isFalse);
  });

  test("a table's row is shown and found by its cells' words", () {
    final note = noteWith(
      body: 'Table test\n| line one<br>line two | Item |\n| --- | --- |',
    );

    expect(note.matchSnippet('two'), 'line one line two · Item');
    expect(note.matchSnippet('br'), isNull, reason: 'the tag is not shown');
  });

  test("a code block's fence is not shown, nor chosen for (KAP-739)", () {
    final note = noteWith(body: 'Snippets\n```dart\nfinal tea = 2;\n```');

    expect(note.matchSnippet('tea'), 'final tea = 2;');
    expect(note.matchSnippet('dart'), isNull, reason: 'the fence is hidden');
    expect(noteLineWords('```'), isEmpty);
    expect(noteLineWords('  ~~~ js'), isEmpty);
    expect(noteLineWords('a ``` b'), 'a ``` b');
  });

  test("a list's marker and a task's box are not shown, nor chosen for", () {
    final note = noteWith(
      body:
          'Trip\n- milk and eggs\n* bread\n1. Draft the plan\n'
          '- [ ] Book flights\n- [x] Pack bags\n☐ Call Ana',
    );

    expect(note.matchSnippet('eggs'), 'milk and eggs');
    expect(note.matchSnippet('bread'), 'bread');
    expect(note.matchSnippet('draft'), 'Draft the plan');
    expect(note.matchSnippet('flights'), 'Book flights');
    expect(note.matchSnippet('pack'), 'Pack bags');
    expect(note.matchSnippet('ana'), 'Call Ana');
    expect(note.matchSnippet('[x]'), isNull, reason: 'the box is not shown');
  });

  test("a # with no space is no heading's mark, and stays", () {
    final note = noteWith(body: 'Trip\n#launch with Priya\n## Plan B');

    expect(note.matchSnippet('priya'), '#launch with Priya');
    expect(note.matchSnippet('#launch'), '#launch with Priya');
    expect(note.matchSnippet('plan'), 'Plan B');
    expect(noteLineWords('#1 priority'), '#1 priority');
  });

  test("a note that opens with a table is titled by its header's words", () {
    expect(
      noteWith(body: '| Day | Place |\n| --- | --- |\n| Mon | Lisbon |').title,
      'Day · Place',
    );
    expect(
      noteWith(body: '| line one<br>line two | a \\| b |\n| --- | --- |').title,
      'line one line two · a | b',
    );
    expect(
      noteWith(body: '|  |  |\n| --- | --- |\n| Mon | Lisbon |').title,
      Note.untitled,
      reason: 'an empty header names nothing',
    );
    expect(noteWith(body: '# Plan\n| a |\n| --- |').title, 'Plan');
  });

  test('quotes keep an exact phrase together', () {
    final note = noteWith(
      body: 'Launch plan\n- Ask Priya about final contrast tokens',
    );

    expect(note.matches('"launch plan" contrast'), isTrue);
    expect(note.matches('"launch contrast"'), isFalse);
  });

  test('speaker names and generated voice content are searchable', () {
    final voice = NoteVoiceRef(
      offset: 0,
      hash: 'voice-1',
      key: Uint8List(32),
      bytes: 128,
      durationMs: 1000,
      transcript: VoiceTranscript(
        lang: 'en',
        engine: 'test',
        at: 1,
        segments: const [
          TranscriptSegment(s: 0, e: 1000, t: 'Review the release'),
        ],
        speakers: const {0: 'Priya Rao'},
      ),
      takes: const [
        VoiceTake(
          kind: VoiceTakeKind.linkedin,
          text: 'The launch announcement is ready.',
          engine: 'test',
          at: 2,
        ),
      ],
    );
    final note = noteWith(
      body: NoteAttachmentRef.placeholder,
      attachments: [voice],
    );

    expect(note.matches('Priya announcement'), isTrue);
    expect(
      note.matchSnippet('announcement'),
      'Post for LinkedIn: The launch announcement is ready.',
    );
  });
}
