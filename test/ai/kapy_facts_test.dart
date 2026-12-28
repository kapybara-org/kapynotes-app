import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_facts.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';

import '../mcp/mcp_test_helpers.dart';

void main() {
  late McpFixture f;
  final today = DateTime.now();

  setUp(() async {
    f = McpFixture();
    await f.tags.load();
    await f.folders.load();
  });

  String facts(String question, {bool hiddenOpen = false}) =>
      kapyFacts(
        topics: kapyFactTopics(question),
        question: question,
        library: f.library,
        today: today,
        streak: 4,
        hiddenOpen: hiddenOpen,
        account: const ['Plan: Pro'],
      ) ??
      '';

  test("the facts say today's weekday with its date", () {
    final text = kapyFacts(
      topics: const {KapyFactTopic.counts},
      question: 'How many notes?',
      library: f.library,
      today: DateTime(2026, 12, 25),
      streak: 0,
    )!;
    expect(text, contains('Today is Friday 25 December 2026.'));
  });

  test('a question picks only what it asks about', () {
    expect(kapyFactTopics('What did I write about Kyoto?'), isEmpty);
    expect(
      kapyFactTopics('How many notes did I write in November?'),
      containsAll([KapyFactTopic.counts]),
    );
    expect(kapyFactTopics('What is my streak'), {KapyFactTopic.counts});
    expect(
      kapyFactTopics('Is dark mode on?'),
      contains(KapyFactTopic.settings),
    );
    expect(
      kapyFactTopics('What is the shortcut for search?'),
      contains(KapyFactTopic.shortcuts),
    );
    expect(
      kapyFactTopics('Which plan am I on, and how many devices?'),
      containsAll([KapyFactTopic.account, KapyFactTopic.counts]),
    );
    expect(kapyFactTopics('kitne notes likhe'), {KapyFactTopic.counts});
    expect(
      kapyFacts(
        topics: const {},
        question: 'x',
        library: f.library,
        today: today,
        streak: 0,
      ),
      isNull,
    );
  });

  test('an everyday question sends no account and no list of every note', () {
    for (final question in [
      'Help me plan my trip to Goa',
      'Am I free on Friday evening?',
      'Summarise my notes about the pro version launch',
      'Make a list of things to pack',
      'Is all of this correct?',
    ]) {
      final topics = kapyFactTopics(question);
      expect(topics, isNot(contains(KapyFactTopic.account)), reason: question);
      expect(topics, isNot(contains(KapyFactTopic.titles)), reason: question);
    }
    expect(kapyFactTopics('List all my notes'), contains(KapyFactTopic.titles));
    expect(
      kapyFactTopics('Am I on the free plan?'),
      contains(KapyFactTopic.account),
    );
  });

  test('counts, the streak and each month’s notes', () {
    final text = facts('How many notes did I make this month, and my streak?');
    expect(text, contains('Writing streak: 4 days in a row'));
    final month = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ][today.month - 1];
    expect(text, contains('$month ${today.year}: 3'));
    expect(text, contains('- Notes: 3 (1 in Archive), drawings: 1'));
    expect(text, isNot(contains('Account')), reason: 'not asked');
  });

  test('locked Hidden Notes leave no trace, counts included; open, they '
      'count', () {
    final locked = [
      facts('How many notes do I have? List all of them'),
      facts('What did I write today?'),
      facts('Show me all my tasks and tags'),
    ].join('\n');
    expect(locked, isNot(contains('Secret diary')));
    expect(locked, isNot(contains('Hidden')));
    expect(locked, contains('- Notes: 3 '));

    final open = facts(
      'How many notes do I have? List all of them',
      hiddenOpen: true,
    );
    expect(open, contains('- Notes: 4 '));
    expect(open, contains('In Hidden Notes, which is open now: 1'));
    expect(open, contains('“Secret diary”'));
  });

  test('a day’s notes and their tasks, and the open tasks', () {
    final day = facts('What’s on my plate today?');
    expect(day, contains('“Trip budget”'));
    expect(day, contains('[open] Book taxi'));
    expect(day, contains('[done] Pack bag'));
    final tasks = facts('What tasks are still open?');
    expect(tasks, contains('Book taxi (in “Trip budget”'));
    expect(tasks, isNot(contains('Pack bag')));
  });

  test('an open task that repeats says how, and when it is next due', () {
    final friday = DateTime(2026, 12, 18);
    final text =
        kapyFacts(
          topics: kapyFactTopics('What tasks are still open?'),
          question: 'What tasks are still open?',
          library: McpLibrary(
            notes: f.notes,
            engine: () => f.engine,
            taskEntry: repeatingTask(
              'Book taxi',
              TaskRepeat.weekly(friday),
              friday,
            ),
          ),
          today: today,
          streak: 4,
          hiddenOpen: false,
          account: const [],
        ) ??
        '';
    expect(text, contains('Book taxi (in “Trip budget”'));
    expect(text, contains(', repeats every Friday, next 2026-12-18)'));
  });

  test('an open task says the day it is due, and its time or that it has '
      'none', () {
    final sunday = DateTime(2026, 12, 27);
    TaskEntry? entry(Note note, TaskLine line) {
      final words = note.body.substring(line.textStart, line.end).trim();
      if (words != 'Book taxi') return null;
      return TaskEntry(
        id: '${note.id}:${line.textStart}',
        noteId: note.id,
        anchor: '1:${line.textStart}',
        words: Stamped(words, 1),
        addedAt: 1,
        time: const Stamped(null, 2),
        day: Stamped(sunday, 2),
      );
    }

    String read(TaskEntry? Function(Note, TaskLine) taskEntry) =>
        kapyFacts(
          topics: kapyFactTopics('What tasks are still open?'),
          question: 'What tasks are still open?',
          library: McpLibrary(
            notes: f.notes,
            engine: () => f.engine,
            taskEntry: taskEntry,
          ),
          today: today,
          streak: 4,
          hiddenOpen: false,
          account: const [],
        ) ??
        '';
    expect(read(entry), contains(', due 2026-12-27, no time)'));
    expect(
      read(
        (note, line) => entry(note, line)?.copyWith(
          time: Stamped(TaskTime(sunday, 14 * 60 + 30, alert: false), 3),
        ),
      ),
      contains(', due 2026-12-27 at 14:30)'),
    );
  });

  test('settings with their values, shortcuts, and the account', () {
    final text = facts(
      'Which settings are on, what is my search shortcut, and my plan?',
    );
    expect(text, contains('- Theme (Appearance): '));
    expect(text, contains('- Format as you type (Notes): On'));
    expect(text, contains('- Plan: Pro'));
  });

  test('asking about notebooks, or folders as they were called, gives the '
      'notebooks by the new word', () {
    f.folders.create('Travel');
    for (final question in [
      'Which notebooks do I have?',
      'What is in my Travel notebook?',
      'Which folders do I have?',
      'मेरी नोटबुक में क्या है?',
    ]) {
      expect(
        kapyFactTopics(question),
        contains(KapyFactTopic.folders),
        reason: question,
      );
      final text = facts(question);
      expect(
        text,
        contains('Notebooks (people may also say folders):'),
        reason: question,
      );
      expect(text, contains('- Travel'), reason: question);
      expect(text, isNot(contains('Folders:')), reason: question);
    }
    expect(
      kapyFactTopics('What did I write about Kyoto?'),
      isNot(contains(KapyFactTopic.folders)),
    );
  });

  test('a note about everything is cut to its room', () {
    for (var i = 0; i < 300; i++) {
      f.notes.create(
        body: 'Note number $i with a longish title',
        authored: false,
      );
    }
    final text = facts('List all my notes, tasks, tags, folders and settings');
    expect(text.length, lessThanOrEqualTo(kapyFactsMaxChars + 2));
  });
}
