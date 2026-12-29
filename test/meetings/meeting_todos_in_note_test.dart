import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/meetings/meeting_block.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../app_test.dart'
    show MemoryStore, notes, prefs, pumpApp, rates, shortcuts, store;
import '../test_fonts.dart';

const _p = NoteAttachmentRef.placeholder;
const _hash = 'meeting-20270108T101500-a9ee088e';
const _deck = 'Send Arjun the pricing deck';
const _call = 'Book the follow-up call';
const _arjunCall = 'Arjun: $_call';
const _title = 'Call with Arjun';

const _todos = [
  MeetingTodo(_deck, who: 'You', due: '2027-01-08'),
  MeetingTodo(_call, who: 'Arjun'),
];

NoteMeetingRef _meeting(int offset, {List<MeetingTodo> todos = _todos}) =>
    NoteMeetingRef(
      offset: offset,
      hash: _hash,
      key: Uint8List(32),
      startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
      durationMs: 31 * 60000,
      stage: MeetingNoteStage.done,
      device: '',
      outline: MeetingOutline(
        engine: 'cloud',
        at: 1,
        summary: 'Arjun wants the pricing deck before the next call.',
        todos: todos,
      ),
    );

const _computer = Size(1100, 760);
const _phone = Size(393, 852);

void main() {
  setUpAll(loadTestFonts);

  late TaskLibrary library;

  setUp(() {
    store = MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    rates = RatesRepository(store);
    shortcuts = ShortcutPrefs(store);
  });

  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  /// The meeting's note, open, with [below] written under the meeting and
  /// [todos] as the meeting left them.
  Future<Note> pumpMeeting(
    WidgetTester tester, {
    required Size size,
    String below = '',
    List<MeetingTodo> todos = _todos,
    Note Function()? before,
  }) async {
    AppPlatform.debugTargetPlatformOverride = size == _phone
        ? TargetPlatform.iOS
        : TargetPlatform.macOS;
    debugDefaultTargetPlatformOverride =
        AppPlatform.debugTargetPlatformOverride;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await notes.load();
    before?.call();
    final body = '$_title\n$_p\n$below';
    final note = notes.create(body: body);
    notes.updateDocument(note.id, body, const [], [
      _meeting(_title.length + 1, todos: todos),
    ]);
    library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await library.load();
    await library.reconcileNow();
    await pumpApp(tester, size: size, tasks: library);
    if (find.byType(MeetingBlock).evaluate().isEmpty) {
      await tester.tap(find.text(_title).first);
      await tester.pumpAndSettle();
    }
    expect(find.byType(MeetingBlock), findsOneWidget);
    return note;
  }

  String body(Note note) => notes.byId(note.id)!.body;

  List<MeetingTodo> todosOf(Note note) => notes
      .byId(note.id)!
      .attachments
      .whereType<NoteMeetingRef>()
      .single
      .outline!
      .todos;

  TaskEntry? entryOf(String words) => library.index.entries
      .where((e) => e.words.v == wordsDigest(words))
      .firstOrNull;

  Finder inBlock(String text) =>
      find.descendant(of: find.byType(MeetingBlock), matching: find.text(text));

  Future<void> addAll(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('meeting-add-todos')));
    await tester.pumpAndSettle();
    addTearDown(() => tester.pump(const Duration(seconds: 10)));
  }

  for (final size in [_computer, _phone]) {
    final at = size == _phone ? 'on a phone' : 'on a computer';

    group(at, () {
      testWidgets('Add to Tasks writes each to-do as a checkbox line of the '
          "meeting's own note, under its block, on its day", (tester) async {
        final note = await pumpMeeting(tester, size: size);
        await addAll(tester);
        expect(body(note), '$_title\n$_p\n☐ $_deck\n☐ $_arjunCall\n');
        final deck = entryOf(_deck)!;
        final call = entryOf(_arjunCall)!;
        expect(deck.noteId, note.id);
        expect(call.noteId, note.id);
        expect(todosOf(note).map((todo) => todo.task), [deck.id, call.id]);
        expect(deck.due?.day, DateTime(2027, 1, 8));
        expect(call.due, isNull);
        expect(notes.notes.where((n) => n.title == 'Tasks'), isEmpty);
        expect(find.text('Added 2 to Tasks'), findsOneWidget);
      });

      testWidgets('an added to-do leaves the block for its own line, never '
          'shown twice', (tester) async {
        final note = await pumpMeeting(tester, size: size);
        final block = tester.getSize(find.byType(MeetingBlock)).height;
        await addAll(tester);

        expect(inBlock('To-dos'), findsNothing);
        expect(inBlock(_deck), findsNothing);
        expect(find.byKey(const ValueKey('meeting-add-todos')), findsNothing);
        expect([
          for (final field in tester.widgetList<NoteField>(
            find.byType(NoteField),
          ))
            ...RegExp(_deck).allMatches(field.controller.text),
        ], hasLength(1));
        expect(
          tester.getSize(find.byType(MeetingBlock)).height,
          lessThan(block),
        );
        expect(todosOf(note).every((todo) => todo.task != null), isTrue);
      });

      testWidgets('one added, the other stays in the block to add', (
        tester,
      ) async {
        final note = await pumpMeeting(
          tester,
          size: size,
          todos: [_todos.first, const MeetingTodo(_call)],
        );
        final now = todosOf(note);
        // As the row's own Add does it.
        final scope = tester.widget<MeetingNoteScope>(
          find.byType(MeetingNoteScope),
        );
        await scope.addTodos(
          note.id,
          notes.byId(note.id)!.attachments.whereType<NoteMeetingRef>().single,
          [1],
        );
        await tester.pumpAndSettle();
        expect(now[1].task, isNull);
        expect(body(note), '$_title\n$_p\n☐ $_call\n');
        expect(inBlock(_deck), findsOneWidget);
        expect(inBlock(_call), findsNothing);
        expect(inBlock('Add to Tasks'), findsOneWidget);

        await scope.addTodos(
          note.id,
          notes.byId(note.id)!.attachments.whereType<NoteMeetingRef>().single,
          [0],
        );
        await tester.pumpAndSettle();
        expect(
          body(note),
          '$_title\n$_p\n☐ $_call\n☐ $_deck\n',
          reason: 'the next goes after those already added',
        );
        expect(inBlock('To-dos'), findsNothing);
      });

      testWidgets("Tasks and Do now show the call's name under them and "
          'open its note', (tester) async {
        final note = await pumpMeeting(
          tester,
          size: size,
          todos: const [MeetingTodo(_deck), MeetingTodo(_call)],
        );
        await addAll(tester);
        await tester.pump(const Duration(seconds: 10));
        if (size == _phone) {
          await tester.tap(find.byKey(const ValueKey('note-back')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('bar-tasks')));
        } else {
          await tester.tap(find.byKey(const ValueKey('rail-tasks')));
        }
        await tester.pumpAndSettle();

        final tasks = tester
            .widget<TasksScreen>(find.byType(TasksScreen).first)
            .controller;
        tasks.doNow(tasks.read().byId(entryOf(_deck)!.id)!);
        await tester.pumpAndSettle();
        final doNow = find.byKey(const ValueKey('tasks-do-now'));
        expect(
          find.descendant(of: doNow, matching: find.text(_deck)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: doNow, matching: find.text(_title)),
          findsOneWidget,
        );

        final row = find.ancestor(
          of: find.text(_call),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget.runtimeType.toString() ==
                (size == _phone ? '_PhoneTaskRow' : '_TaskRow'),
          ),
        );
        expect(
          find.descendant(of: row, matching: find.text(_title)),
          findsOneWidget,
        );
        if (size == _phone) {
          await tester.longPress(
            find.descendant(of: row, matching: find.text(_call)),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('task-menu-Open note')));
        } else {
          await tester.tap(
            find.descendant(of: row, matching: find.text(_call)),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('task-menu-Open in Notes')),
          );
        }
        await tester.pumpAndSettle();
        final editor = find.byType(NoteEditor).hitTestable();
        expect(tester.widget<NoteEditor>(editor.first).noteId, note.id);
      });

      testWidgets('a tick in the note is the tick in Tasks, and back', (
        tester,
      ) async {
        final note = await pumpMeeting(tester, size: size);
        await addAll(tester);
        final id = entryOf(_deck)!.id;

        final current = body(note);
        final box = current.indexOf('☐ $_deck');
        notes.updateDocument(
          note.id,
          current.replaceRange(box, box + 1, '☑'),
          const [],
          null,
          (start: box, oldEnd: box + 1, newEnd: box + 1),
        );
        await library.reconcileNow();
        await tester.pumpAndSettle();
        expect(library.index.byId(id)?.doneAt, isNotNull);
        expect(inBlock(_deck), findsNothing, reason: 'ticked, still its line');
      });

      testWidgets('Undo takes the lines back out and offers the to-dos '
          'again', (tester) async {
        final note = await pumpMeeting(tester, size: size);
        await addAll(tester);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();

        expect(body(note), '$_title\n$_p\n');
        expect(todosOf(note), _todos);
        expect(entryOf(_deck), isNull);
        expect(inBlock(_deck), findsOneWidget);
        expect(inBlock('Add 2 to Tasks'), findsOneWidget);
      });

      testWidgets('a line deleted later stands in the block again with Add, '
          'and taking the deletion back leaves it a line again', (
        tester,
      ) async {
        final note = await pumpMeeting(tester, size: size);
        await addAll(tester);
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        final field = tester.widget<NoteField>(find.byType(NoteField));
        final added = field.controller.text;
        final line = '☐ $_deck\n';
        expect(added, contains(line));

        if (size == _phone) {
          field.controller.text = added.replaceFirst(line, '');
        } else {
          // Selected and deleted with the keyboard, so ⌘Z can take it back.
          await tester.tap(find.byType(NoteField));
          await tester.pumpAndSettle();
          final start = added.indexOf(line);
          field.controller.selection = TextSelection(
            baseOffset: start,
            extentOffset: start + line.length,
          );
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        }
        await tester.pumpAndSettle();
        await library.reconcileNow();
        await tester.pumpAndSettle();
        expect(body(note), isNot(contains(_deck)));
        expect(entryOf(_deck), isNull);
        expect(inBlock(_deck), findsOneWidget);
        expect(inBlock('Add to Tasks'), findsOneWidget, reason: 'the heading');
        expect(find.byTooltip('In Tasks'), findsNothing);
        expect(inBlock(_arjunCall), findsNothing);

        if (size == _phone) {
          field.controller.text = added;
        } else {
          // The editor's own Undo, ⌘Z.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        }
        await tester.pumpAndSettle();
        await library.reconcileNow();
        await tester.pumpAndSettle();
        expect(body(note), contains(line));
        expect(inBlock(_deck), findsNothing);
        expect(find.byKey(const ValueKey('meeting-add-todos')), findsNothing);

        field.controller.text = added.replaceFirst(line, '');
        await tester.pumpAndSettle();
        await library.reconcileNow();
        await tester.pumpAndSettle();
        await addAll(tester);
        expect(
          body(note),
          matches(RegExp('^$_title\n$_p\n\n?☐ $_arjunCall\n☐ $_deck\n?\$')),
          reason:
              'added again, after the line still there, past the empty '
              'line a computer opens for typing at the end',
        );
        expect(todosOf(note).first.task, entryOf(_deck)!.id);
        expect(inBlock('To-dos'), findsNothing);
      });

      testWidgets('a note with text under the meeting gets the lines right '
          'under the block, an empty line above the text, and Undo leaves it '
          'as it was', (tester) async {
        final note = await pumpMeeting(
          tester,
          size: size,
          below: '10:15 – 10:45 · Arjun Mehta\nAgenda\n• Pricing',
        );
        await addAll(tester);
        expect(
          body(note),
          '$_title\n$_p\n☐ $_deck\n☐ $_arjunCall\n\n'
          '10:15 – 10:45 · Arjun Mehta\nAgenda\n• Pricing',
          reason: 'an empty line keeps the text below from reading as a to-do',
        );

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(
          body(note),
          '$_title\n$_p\n10:15 – 10:45 · Arjun Mehta\nAgenda\n• Pricing',
        );
      });

      testWidgets('an archived meeting note, whose lines Tasks leaves out, '
          'sends them to the note Tasks as before, and Undo takes them back', (
        tester,
      ) async {
        final note = await pumpMeeting(tester, size: size);
        final scope = tester.widget<MeetingNoteScope>(
          find.byType(MeetingNoteScope),
        );
        notes.archive(note.id);
        await tester.pumpAndSettle();
        // As the block's Add would, from the note open in Archive.
        await scope.addTodos(
          note.id,
          notes.byId(note.id)!.attachments.whereType<NoteMeetingRef>().single,
          [0, 1],
        );
        await tester.pumpAndSettle();
        addTearDown(() => tester.pump(const Duration(seconds: 10)));

        expect(body(note), '$_title\n$_p\n');
        final home = notes.notes.singleWhere((n) => n.title == 'Tasks');
        expect(home.body, 'Tasks\n☐ $_deck\n☐ $_arjunCall');
        expect(todosOf(note).map((todo) => todo.task), [
          entryOf(_deck)!.id,
          entryOf(_arjunCall)!.id,
        ]);
        expect(find.text('Added 2 to Tasks'), findsOneWidget);

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(
          notes.notes.where((n) => n.title == 'Tasks'),
          isEmpty,
          reason: 'the note these made goes with them',
        );
        expect(todosOf(note), _todos);
        expect(entryOf(_deck), isNull);
      });

      testWidgets('what 1.40.0 put into the note Tasks stays there, and the '
          'block still shows it in Tasks', (tester) async {
        late Note tasks;
        final note = await pumpMeeting(
          tester,
          size: size,
          before: () => tasks = notes.create(body: 'Tasks\n☐ $_deck'),
        );
        final id = entryOf(_deck)!.id;
        notes.updateAttachment(note.id, _hash, (current) {
          final ref = current as NoteMeetingRef;
          return ref.copyWith(
            outline: ref.outline!.withTodos([
              ref.outline!.todos.first.added(id),
              ref.outline!.todos.last,
            ]),
          );
        });
        await tester.pumpAndSettle();
        final stored = notes.byId(note.id)!.attachments.single.toJson();

        expect(inBlock(_deck), findsOneWidget);
        expect(inBlock('Add to Tasks'), findsOneWidget, reason: 'the other');
        expect(body(note), '$_title\n$_p\n');
        expect(notes.byId(tasks.id)!.body, 'Tasks\n☐ $_deck');
        expect(entryOf(_deck)!.noteId, tasks.id);
        expect(notes.byId(note.id)!.attachments.single.toJson(), stored);
      });
    });
  }
}
