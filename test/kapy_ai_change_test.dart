import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/ask_dates.dart';
import 'package:kapy_notes/ai/kapy_actions.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/task_note.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_change.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';

KapyMessage _answer(KapyAct act) => KapyMessage(
  id: 'a1',
  role: KapyRole.assistant,
  text: 'Done.',
  at: DateTime(2026, 12, 3),
  act: act,
);

void main() {
  late FakeKapyAi ai;
  late List<String> opened;
  late List<Uri> launched;

  setUp(() {
    ai = FakeKapyAi(pro: true);
    opened = [];
    launched = [];
  });

  Future<void> pump(WidgetTester tester, KapyAct act) => tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      home: Scaffold(
        body: SizedBox(
          width: 320,
          child: KapyAiChange(
            kapyAi: ai,
            message: _answer(act),
            noteOf: (id) => switch (id) {
              'packing' => (title: 'Kyoto packing', archived: false),
              'rahul' => (title: 'Rahul Sharma, Acme Corp', archived: false),
              _ => null,
            },
            onOpenNote: opened.add,
            launch: (uri) async => launched.add(uri),
          ),
        ),
      ),
    ),
  );

  test('the line says what changed in plain words', () {
    String say(KapyAct act) => KapyAiChange.summary(act);
    const applied = KapyActStatus.applied;
    expect(
      say(const KapyAct(status: applied, changed: 4, tasks: 4)),
      'Turned 4 lines into tasks',
    );
    expect(
      say(const KapyAct(status: applied, added: 4, tasks: 4)),
      'Added 4 tasks',
    );
    expect(
      say(const KapyAct(status: applied, added: 1, tasks: 1)),
      'Added a task',
    );
    expect(
      say(const KapyAct(status: applied, changed: 4, tasks: 4, removed: 1)),
      'Turned 4 lines into tasks, removed 1',
    );
    expect(
      say(const KapyAct(status: applied, added: 2, tasks: 2, removed: 3)),
      'Added 2 tasks, removed 3',
    );
    expect(
      say(const KapyAct(status: applied, changed: 5, removed: 2)),
      'Changed 5 lines, removed 2',
    );
    expect(say(const KapyAct(status: applied, changed: 1)), 'Changed 1 line');
    expect(say(const KapyAct(status: applied, removed: 3)), 'Removed 3 lines');
    expect(say(const KapyAct(status: applied, added: 1)), 'Added a line');
    expect(
      say(
        const KapyAct(
          status: applied,
          added: 6,
          sources: ['https://kyoto.travel/en/'],
        ),
      ),
      'Added a section',
    );
  });

  testWidgets('a made change offers Undo while it can, and Show changes lists '
      'each line', (tester) async {
    const act = KapyAct(
      status: KapyActStatus.applied,
      changed: 1,
      tasks: 1,
      noteId: 'kyoto',
      lines: [
        (added: false, text: 'Suica card'),
        (added: true, text: 'Buy a Suica card'),
      ],
    );
    ai.undoable.add('a1');
    await pump(tester, act);
    expect(find.text('Turned 1 line into tasks'), findsOneWidget);
    expect(find.text('Suica card'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-show-changes')));
    await tester.pump();
    expect(find.text('Hide changes'), findsOneWidget);
    final gone = tester.widget<Text>(find.text('Suica card'));
    expect(gone.style!.decoration, TextDecoration.lineThrough);
    expect(find.text('Buy a Suica card'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-undo')));
    expect(ai.calls, ['undo:a1']);

    ai.undoable.clear();
    await pump(tester, act);
    expect(find.byKey(const ValueKey('kapy-ai-undo')), findsNothing);
  });

  testWidgets('what Kapy AI did in the app is listed with one Undo, and '
      'each step that waits for the person has its own button', (tester) async {
    const act = KapyAct(
      status: KapyActStatus.applied,
      done: ['Pinned “Pricing”', 'Set “Light or dark” to Dark'],
      steps: [
        KapyStep(KapyStepKind.deleteNote, 'Delete “Old list”', id: 'old'),
      ],
      refused: ['There’s no note called “Taxes”.'],
    );
    ai.undoable.add('a1');
    await pump(tester, act);
    expect(find.text('Pinned “Pricing”'), findsOneWidget);
    expect(find.text('Set “Light or dark” to Dark'), findsOneWidget);
    expect(find.text('Delete “Old list”'), findsOneWidget);
    expect(find.text('There’s no note called “Taxes”.'), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-undo')), findsOneWidget);
    expect(find.text('Undo all'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-step-0')));
    expect(ai.calls, ['step:deleteNote']);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-undo')));
    expect(ai.calls, ['step:deleteNote', 'undo:a1']);

    await pump(
      tester,
      const KapyAct(status: KapyActStatus.undone, done: ['Pinned “Pricing”']),
    );
    expect(
      find.text('Undone. Your notes and settings are back as they were.'),
      findsOneWidget,
    );
    expect(find.text('Pinned “Pricing”'), findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-step-0')), findsNothing);
  });

  test('what an answer did in the app survives its record', () {
    const act = KapyAct(
      status: KapyActStatus.applied,
      done: ['Pinned “Pricing”'],
      steps: [KapyStep(KapyStepKind.signOut, 'Sign out of this device')],
      refused: ['No.'],
    );
    expect(KapyAct.fromJson(act.toJson()), act);
    expect(
      KapyAct.fromJson({
        'status': 'applied',
        'steps': [
          {'kind': 'formatDisk', 'label': 'x'},
          'nonsense',
        ],
      })!.steps,
      isEmpty,
    );
  });

  testWidgets('undone, it says so and offers nothing more', (tester) async {
    ai.undoable.add('a1');
    await pump(
      tester,
      const KapyAct(
        status: KapyActStatus.undone,
        changed: 1,
        noteId: 'kyoto',
        lines: [(added: true, text: 'x')],
      ),
    );
    expect(find.text('Undone. The note is back as it was.'), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-undo')), findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-show-changes')), findsNothing);
  });

  testWidgets('a suggestion says nothing has changed, with Apply and Dismiss '
      'while they can still be used', (tester) async {
    const act = KapyAct(
      status: KapyActStatus.suggested,
      removesMost: true,
      noteId: 'kyoto',
    );
    ai.applicable.add('a1');
    await pump(tester, act);
    expect(
      find.text('This would remove most of the note. Nothing has changed yet.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('kapy-ai-apply')));
    await tester.tap(find.byKey(const ValueKey('kapy-ai-dismiss')));
    expect(ai.calls, ['apply:a1', 'dismiss:a1']);

    ai.applicable.clear();
    await pump(tester, act);
    expect(find.byKey(const ValueKey('kapy-ai-apply')), findsNothing);
  });

  testWidgets('a new note is named and opens, and a search shows each '
      'site it read', (tester) async {
    ai.undoable.add('a1');
    await pump(
      tester,
      const KapyAct(
        status: KapyActStatus.applied,
        newNoteId: 'packing',
        sources: ['https://www.japan.travel/en/', 'http://plain.example/'],
      ),
    );
    expect(
      find.text('Made a new note: Kyoto packing', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('kapy-ai-new-note-packing')));
    expect(opened, ['packing']);
    expect(find.textContaining('Searched for'), findsNothing);
    await tester.tap(find.text('japan.travel'));
    await tester.tap(find.text('plain.example'));
    expect(launched, [Uri.parse('https://www.japan.travel/en/')]);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-undo')));
    expect(ai.calls, ['undo:a1']);
  });

  testWidgets('looking things up asks once, saying what it sends and costs', (
    tester,
  ) async {
    Future<void> notice(bool own) => tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 340,
            child: KapyAiNotice(
              kapyAi: ai,
              pending: KapyResearchConsent(own: own),
              onPickAnother: () {},
              onManageAccounts: () {},
            ),
          ),
        ),
      ),
    );
    await notice(false);
    expect(find.text('Before looking things up'), findsOneWidget);
    expect(
      find.textContaining('to a web search service, which may keep them'),
      findsOneWidget,
    );
    expect(find.textContaining('Nothing else from your notes'), findsOneWidget);
    expect(find.textContaining('Each search takes 2 credits.'), findsOneWidget);
    await tester.tap(find.text('Look it up'));
    await tester.tap(find.text('Change without looking up'));
    expect(ai.calls, ['proceed', 'withoutLookingUp']);

    await notice(true);
    expect(find.textContaining('through your key'), findsOneWidget);
    expect(find.textContaining('which may keep them'), findsOneWidget);
    expect(find.textContaining('Exa'), findsNothing);
    expect(find.textContaining('credits'), findsNothing);
  });

  testWidgets('a note made from what was sent names the note and its task, '
      'each opening the note, with one Undo', (tester) async {
    final act = KapyAct(
      status: KapyActStatus.applied,
      taskNoteId: 'rahul',
      task: KapyTaskMade(
        text: 'Call Rahul Sharma',
        when: AskWhen(DateTime(2027, 12, 7), minute: 540, nextYear: true),
        reminds: true,
      ),
    );
    ai.undoable.add('a1');
    await pump(tester, act);
    expect(
      find.text('Made a new note: Rahul Sharma, Acme Corp', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text(
        'Task: Call Rahul Sharma · 7 Dec 2027, 9:00 · with a reminder',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        '7 Dec has passed this year, so the task is for 7 Dec 2027, 9:00.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('can’t remind you'), findsNothing);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-new-task-rahul')));
    expect(ai.calls, ['markTask:a1']);
    expect(opened, ['rahul']);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-new-note-rahul')));
    expect(opened, ['rahul', 'rahul']);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-undo')));
    expect(ai.calls, ['markTask:a1', 'undo:a1']);
  });

  test('the lines under a task say only what applies to its date', () {
    expect(KapyAiChange.taskLines(null), isEmpty);
    expect(
      KapyAiChange.taskLines(const KapyTaskMade(text: 'Call Rahul')),
      isEmpty,
    );
    expect(
      KapyAiChange.taskLines(
        const KapyTaskMade(text: 'Call Rahul', dateDropped: true),
      ),
      ['The date you gave has passed, so the task has no date.'],
    );
    expect(
      KapyAiChange.taskLines(
        KapyTaskMade(
          text: 'Call Rahul · 24 Dec 2026',
          when: AskWhen(DateTime(2026, 12, 24)),
        ),
      ),
      ['Kapy Notes can’t remind you yet, so the date is in the task.'],
    );
    expect(
      KapyAiChange.taskLines(
        KapyTaskMade(
          text: 'Call Rahul',
          when: AskWhen(DateTime(2026, 12, 24), minute: 540),
        ),
      ),
      [
        'Kapy AI couldn’t set the task’s time, 24 Dec 2026, 9:00. Open the '
            'task to set it.',
      ],
    );
    expect(
      KapyAiChange.taskLines(
        KapyTaskMade(
          text: 'Call Rahul',
          when: AskWhen(DateTime(2026, 12, 24), minute: 540),
          reminds: true,
        ),
      ),
      isEmpty,
    );
    expect(
      KapyAiChange.taskLines(
        KapyTaskMade(
          text: 'Call Rahul · 23 Dec 2026, 9:00',
          when: AskWhen(DateTime(2026, 12, 23), minute: 540),
          timePassed: true,
        ),
      ),
      ['23 Dec 2026, 9:00 had already gone, so the task has no reminder.'],
    );
  });

  testWidgets('a task whose note has gone opens nothing', (tester) async {
    await pump(
      tester,
      const KapyAct(
        status: KapyActStatus.applied,
        taskNoteId: 'gone',
        task: KapyTaskMade(text: 'Call Rahul'),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('kapy-ai-new-task-gone')));
    expect(opened, isEmpty);
    expect(ai.calls, isEmpty);
  });

  testWidgets('a new note that has gone says so in one line', (tester) async {
    await pump(
      tester,
      const KapyAct(status: KapyActStatus.applied, newNoteId: 'gone'),
    );
    expect(
      find.text(
        'Made a new note, which isn’t here any more',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Note not available'), findsNothing);
  });

  testWidgets('a change made where nothing could be looked up says so', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: KapyAiChange(
              kapyAi: ai,
              message: KapyMessage(
                id: 'a2',
                role: KapyRole.assistant,
                text: 'Added.',
                at: DateTime(2026, 12, 3),
                leftOut: const ['Looking things up needs Kapy AI Cloud.'],
                act: const KapyAct(
                  status: KapyActStatus.applied,
                  added: 1,
                  noteId: 'kyoto',
                ),
              ),
              noteOf: (_) => null,
              onOpenNote: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('Added a line'), findsOneWidget);
    expect(find.text('Looking things up needs Kapy AI Cloud.'), findsOneWidget);
  });
}
