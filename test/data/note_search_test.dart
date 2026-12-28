import 'dart:typed_data';

import 'package:flutter/widgets.dart' show StringCharacters;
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
  test('the words found are where they first are on the line that holds the '
      'most of them (KAP-1049)', () {
    final note = noteWith(
      body:
          'Trip\nBook the hotel in Lisbon\nA day in Cascais, by train\n'
          'Cascais again',
    );
    final cascais = note.body.indexOf('Cascais');
    expect(note.matchOffset('cascais'), cascais);
    expect(note.matchOffset('train cascais'), cascais);
    expect(note.matchOffset('LISBON'), note.body.indexOf('Lisbon'));
    expect(note.matchOffset('"in cascais"'), note.body.indexOf('in Cascais'));
    expect(note.matchOffset('Porto'), isNull);
    expect(note.matchOffset(''), isNull);
  });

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

  group('a long first line is titled by its first words (KAP-746)', () {
    const pasted =
        'This is a very long single line that somebody pasted into a brand '
        'new note from a web page and it keeps going';

    test('cut after the last word that starts within 60 characters', () {
      final title = noteWith(body: '$pasted\nMore').title;
      expect(
        title,
        'This is a very long single line that somebody pasted into a…',
      );
      expect(
        pasted.substring(0, Note.titleCut(pasted)),
        'This is a very long single line that somebody pasted into a ',
      );
    });

    test('the word that crosses 60 stays whole, and so does its start', () {
      final line = '${'word ' * 11}crossing the line';
      expect(line.indexOf('crossing'), lessThan(Note.titleLimit));
      expect(line.indexOf('crossing') + 8, greaterThan(Note.titleLimit));
      expect(Note.titleCut(line), line.indexOf('crossing') + 8);
      for (var typed = 56; typed <= line.indexOf('crossing') + 8; typed++) {
        expect(
          Note.titleCut(line.substring(0, typed)),
          typed,
          reason: 'a word being typed across 60 stays at the title size',
        );
      }
      expect(
        Note.titleCut('${line.substring(0, line.indexOf(' the'))} t'),
        line.indexOf(' the'),
        reason: 'the next word starts past 60',
      );
    });

    test('one word longer than 80 characters is cut at 80, never inside a '
        'character', () {
      final address = 'https://example.com/${'a' * 40}/${'😀' * 40}';
      final title = noteWith(body: address).title;
      expect(title.characters.length, 81);
      expect(title, endsWith('😀…'));
    });

    test('a comma or a dash at the cut is left out before the ellipsis', () {
      final line = '${'x' * 50} words, and dashes — more and more and more';
      expect(noteWith(body: line).title, '${'x' * 50} words, and…');
      expect(
        noteWith(body: '${'x' * 50} sixtyty, ${'y' * 30}').title,
        '${'x' * 50} sixtyty…',
      );
    });

    test('a title of 60 characters or fewer is left as written', () {
      final line = 'x' * 60;
      expect(noteWith(body: line).title, line);
      expect(Note.titleCut(line), 60);
    });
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

  test("a meeting's summary, decisions, to-dos and words are searched and "
      'read, as a voice note\'s are', () {
    final meeting = NoteMeetingRef(
      offset: 0,
      hash: 'meeting-20270108T101500-a9ee088e',
      key: Uint8List(32),
      startedAt: DateTime.utc(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
      durationMs: 42 * 60000,
      stage: MeetingNoteStage.done,
      device: 'MacBook Air',
      transcript: VoiceTranscript(
        lang: 'en',
        engine: 'test',
        at: 1,
        segments: const [
          TranscriptSegment(s: 0, e: 4000, t: 'The pricing page slips a week'),
        ],
      ),
      outline: MeetingOutline(
        engine: 'test',
        at: 2,
        summary: 'Agreed to ship the beta on Friday.',
        decisions: const [MeetingMoment(60000, 'Keep the free tier')],
        todos: const [MeetingTodo('Send Priya the contract', who: 'You')],
      ),
    );
    final note = noteWith(
      body: 'Weekly design sync\n${NoteAttachmentRef.placeholder}',
      attachments: [meeting],
    );

    expect(note.matches('beta friday'), isTrue);
    expect(note.matches('free tier'), isTrue);
    expect(note.matches('contract'), isTrue);
    expect(note.matches('pricing slips'), isTrue);
    expect(note.matchSnippet('contract'), '🎙 Send Priya the contract');
    expect(
      note.readText(const {}),
      allOf(
        contains('Agreed to ship the beta on Friday.'),
        contains('Keep the free tier'),
        contains('Send Priya the contract'),
        contains('The pricing page slips a week'),
      ),
    );
    expect(
      note.readText(const {}).indexOf('Agreed to ship'),
      lessThan(note.readText(const {}).indexOf('The pricing page')),
      reason: 'what it came to before what was said',
    );
  });
}
