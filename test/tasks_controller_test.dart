import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/tasks/task_choice.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'tasks-controller-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  late DateTime clock;
  late NotesStore notes;
  late TaskLibrary library;
  late TasksController tasks;
  var editable = true;

  setUp(() async {
    editable = true;
    clock = DateTime(2026, 11, 17, 9);
    final store = _MemoryStore();
    notes = NotesStore(store);
    library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => clock,
    );
    await notes.load();
    await library.load();
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => editable,
      now: () => clock,
    );
  });

  tearDown(() {
    tasks.dispose();
    library.dispose();
  });

  void later() => clock = clock.add(const Duration(minutes: 1));

  List<String> open() => [for (final item in tasks.read().open) item.words];

  test('a task with no note goes into a Tasks note made on first use, and '
      'the next one joins it at the end', () async {
    final first = await tasks.add('Pay the electricity bill');
    later();
    final second = await tasks.add('  Renew the domain  ');

    final board = tasks.read();
    expect(
      board.home?.body,
      'Tasks\n☐ Pay the electricity bill\n☐ Renew the domain',
    );
    expect([for (final item in board.open) item.id], [first, second]);
    expect(board.open.every(board.isHome), isTrue);
  });

  test('a task added to a note goes at the end of its text', () async {
    final note = notes.create(body: 'Trip\n☐ Book flights');
    await tasks.reconcileNow();
    later();
    await tasks.add('Learn phrases', noteId: note.id);

    expect(notes.byId(note.id)!.body, 'Trip\n☐ Book flights\n☐ Learn phrases');
    expect(open(), ['Book flights', 'Learn phrases']);
  });

  test('a task added at a line of a note goes on that line, the text after '
      'it moved down, and its attachments stay where they were', () async {
    const p = NoteAttachmentRef.placeholder;
    const body = 'Call with Arjun\n$p\nAgenda';
    final made = notes.create(body: body);
    final file = NoteFileRef(
      offset: 16,
      hash: 'h',
      key: Uint8List(32),
      mime: 'application/pdf',
      bytes: 1,
      name: 'deck.pdf',
    );
    notes.updateDocument(made.id, body, const [], [file]);
    await tasks.reconcileNow();
    later();
    final id = await tasks.add('Send the deck', noteId: made.id, at: 18);

    final note = notes.byId(made.id)!;
    expect(note.body, 'Call with Arjun\n$p\n☐ Send the deck\n\nAgenda');
    expect(note.attachments.single.offset, 16);
    expect(tasks.read().byId(id!)?.note.id, made.id);

    later();
    await tasks.add('Book the call', noteId: made.id, at: 34);
    expect(
      notes.byId(made.id)!.body,
      'Call with Arjun\n$p\n☐ Send the deck\n☐ Book the call\n\nAgenda',
      reason: 'above an empty line, none more',
    );
    expect(tasks.removeEmptyLine(made.id, 50), isTrue);
    expect(tasks.removeEmptyLine(made.id, 34), isFalse, reason: 'not empty');
    expect(
      notes.byId(made.id)!.body,
      'Call with Arjun\n$p\n☐ Send the deck\n☐ Book the call\nAgenda',
    );
  });

  test('a task at a line the index never takes in leaves the note as it '
      'was, and a note this person cannot change gets none', () async {
    const body = 'Notes\n```\ncode\n```';
    final note = notes.create(body: body);
    await tasks.reconcileNow();
    later();
    expect(await tasks.add('In code', noteId: note.id, at: 10), isNull);
    expect(notes.byId(note.id)!.body, body);

    editable = false;
    expect(await tasks.add('Not mine', noteId: note.id, at: 6), isNull);
    expect(notes.byId(note.id)!.body, body);
  });

  test('ticking writes the box in the note, both styles, and unticking from '
      'Done puts the task back at the end', () async {
    final note = notes.create(body: 'Car\n- [ ] Call the garage\n☐ Wash it');
    await tasks.reconcileNow();
    later();
    await tasks.setDone(tasks.read().open.first, done: true);

    expect(notes.byId(note.id)!.body, 'Car\n- [x] Call the garage\n☐ Wash it');
    expect(open(), ['Wash it']);
    expect(tasks.read().done.single.doneAt, clock);

    later();
    await tasks.setDone(tasks.read().done.single, done: false);
    expect(notes.byId(note.id)!.body, 'Car\n- [ ] Call the garage\n☐ Wash it');
    expect(open(), ['Wash it', 'Call the garage']);
  });

  test(
    'Done on a note that can\'t be edited leaves Do now as it was',
    () async {
      final note = notes.create(body: 'Trip\n☐ Book flights\n☐ Learn phrases');
      await tasks.reconcileNow();
      later();
      final first = tasks.read().open.first;
      tasks.doNow(first);
      editable = false;
      later();
      await tasks.finish(tasks.read().open.first);

      expect(
        notes.byId(note.id)!.body,
        'Trip\n☐ Book flights\n☐ Learn phrases',
      );
      expect(tasks.read().done, isEmpty);
      expect(open(), ['Book flights', 'Learn phrases']);
      expect(tasks.read().open.first.doNow, isTrue);
      expect(tasks.justDone, isNull);
      expect(
        tasks.choiceIn(null).stage,
        isA<DoNowStage>().having((s) => s.item.id, 'item', first.id),
      );
    },
  );

  test('a tick in the note itself reaches Tasks', () async {
    final note = notes.create(body: 'Car\n☐ Call the garage');
    await tasks.reconcileNow();
    notes.updateBody(note.id, 'Car\n☑ Call the garage');
    await tasks.reconcileNow();

    expect(open(), isEmpty);
    expect(tasks.read().done.single.words, 'Call the garage');
  });

  test('Not finished sends a task to the end without its dot', () async {
    notes.create(body: 'List\n☐ One\n☐ Two\n☐ Three');
    await tasks.reconcileNow();
    final one = tasks.read().open.first;
    tasks.doNow(one);
    expect(tasks.read().open.first.doNow, isTrue);

    later();
    tasks.sendToEnd(tasks.read().open.first);
    final board = tasks.read();
    expect(open(), ['Two', 'Three', 'One']);
    expect(board.open.last.dotted || board.open.last.doNow, isFalse);
  });

  test('Do now clears the one in another note too', () async {
    notes.create(body: 'List\n☐ One\n☐ Two');
    notes.create(body: 'Home\n☐ Sweep\n☐ Mop');
    await tasks.reconcileNow();
    TaskItem item(String words) =>
        tasks.read().open.firstWhere((i) => i.words == words);

    tasks.doNow(item('Sweep'));
    tasks.doNow(item('One'));

    expect(item('One').entry.doNow.v, isTrue);
    expect(item('Sweep').entry.doNow.v, isFalse);
    expect(item('Sweep').dotted, isTrue);
  });

  test(
    'one task is Do now at a time, and clearing the picks clears every dot',
    () async {
      notes.create(body: 'List\n☐ One\n☐ Two\n☐ Three');
      await tasks.reconcileNow();
      var board = tasks.read();
      tasks.dot(board.open[0]);
      tasks.doNow(board.open[1]);
      board = tasks.read();
      tasks.doNow(board.open[2]);

      board = tasks.read();
      expect([for (final i in board.open) i.doNow], [false, false, true]);
      expect([for (final i in board.open) i.dotted], [true, true, true]);

      tasks.clearPicks(board.open);
      board = tasks.read();
      expect(board.open.any((i) => i.dotted || i.doNow), isFalse);
    },
  );

  test('when two devices each made a different task Do now, the newer Do now '
      'wins and the other task reads as picked', () async {
    notes.create(body: 'List\n☐ One\n☐ Two\n☐ Three');
    await tasks.reconcileNow();
    final board = tasks.read();
    final far = clock.millisecondsSinceEpoch + 100000;
    void stored(int i, int at) => tasks.index.update(
      tasks.index
          .byId(board.open[i].id)!
          .copyWith(dot: Stamped(true, at), doNow: Stamped(true, at)),
    );
    stored(0, far + 50);
    stored(2, far);

    var now = tasks.read();
    expect([for (final i in now.open) i.doNow], [true, false, false]);
    expect([for (final i in now.open) i.dotted], [true, false, true]);

    tasks.takeOutOfUpNext(now.open[2]);
    expect(tasks.index.byId(now.open[2].id)!.doNow.v, isFalse);
    await tasks.setDone(tasks.read().open[0], done: true);
    now = tasks.read();
    expect([for (final i in now.open) i.doNow], [false, false]);
    expect([for (final i in now.open) i.dotted], [false, false]);
  });

  test('taking one task out of Up next leaves Do now and every other pick '
      'as they are', () async {
    notes.create(body: 'List\n☐ One\n☐ Two\n☐ Three');
    await tasks.reconcileNow();
    var board = tasks.read();
    tasks.dot(board.open[0]);
    tasks.dot(board.open[2]);
    later();
    tasks.doNow(board.open[1]);
    later();
    tasks.takeOutOfUpNext(tasks.read().open[0]);

    board = tasks.read();
    expect([for (final i in board.open) i.doNow], [false, true, false]);
    expect([for (final i in board.open) i.dotted], [false, true, true]);
  });

  test('Remove takes the line out, and undo puts it back in its place in '
      'the list', () async {
    final note = notes.create(body: 'List\n☐ One\n☐ Two\n☐ Three');
    await tasks.reconcileNow();
    final two = tasks.read().open[1];
    tasks.dot(two);

    later();
    final undo = await tasks.remove(tasks.read().open[1]);
    expect(notes.byId(note.id)!.body, 'List\n☐ One\n☐ Three');
    expect(open(), ['One', 'Three']);

    later();
    await undo!();
    expect(notes.byId(note.id)!.body, 'List\n☐ One\n☐ Two\n☐ Three');
    expect(open(), ['One', 'Two', 'Three']);
    expect(tasks.read().open[1].dotted, isTrue);
  });

  test(
    'a task in a note this person cannot change is only dismissed',
    () async {
      final note = notes.create(body: 'Shared\n☐ Theirs');
      await tasks.reconcileNow();
      final readOnly = TasksController(
        notes: notes,
        library: library,
        canEdit: (_) => false,
        now: () => clock,
      );
      addTearDown(readOnly.dispose);

      final undo = await readOnly.remove(readOnly.read().open.single);
      expect(notes.byId(note.id)!.body, 'Shared\n☐ Theirs');
      expect(readOnly.read().open, isEmpty);
      await undo!();
      expect(readOnly.read().open.single.words, 'Theirs');
    },
  );

  test('a task untouched for 14 days asks whether it is still wanted until '
      'it is kept', () async {
    notes.create(body: 'List\n☐ Old');
    await tasks.reconcileNow();
    clock = clock.add(TaskBoard.staleAfter);
    final item = tasks.read().open.single;
    expect(
      clock.millisecondsSinceEpoch - item.lastTouched >=
          TaskBoard.staleAfter.inMilliseconds,
      isTrue,
    );
    tasks.keep(item);
    expect(tasks.read().open.single.lastTouched, clock.millisecondsSinceEpoch);
  });

  group('editing in Tasks', () {
    test('new words go on the task\'s line and it keeps its place, picks and '
        'time, even when the first letter changes', () async {
      final note = notes.create(body: 'List\n☐ one\n☐ send the deck\n☐ Three');
      await tasks.reconcileNow();
      final deck = tasks.read().open[1];
      tasks.dot(deck);
      final time = TaskTime(DateTime(2026, 11, 18), 600, alert: true);
      tasks.setTime(deck, time);

      later();
      expect(await tasks.setWords(deck, 'Send the deck to Arjun'), isNotNull);
      expect(
        notes.byId(note.id)!.body,
        'List\n☐ one\n☐ Send the deck to Arjun\n☐ Three',
      );
      final now = tasks.read().open[1];
      expect(now.words, 'Send the deck to Arjun');
      expect(now.dotted, isTrue);
      expect(now.entry.time.v, time);
      expect(open(), ['one', 'Send the deck to Arjun', 'Three']);
    });

    test('words stay on one line, and empty words change nothing', () async {
      final note = notes.create(body: 'List\n☐ One');
      await tasks.reconcileNow();
      final one = tasks.read().open.single;
      expect(await tasks.setWords(one, '   '), isNull);
      expect(await tasks.setWords(one, 'Two\nlines '), isNotNull);
      expect(notes.byId(note.id)!.body, 'List\n☐ Two lines');
    });

    test('a note shared to view only takes no new words', () async {
      final note = notes.create(body: 'Shared\n☐ Theirs');
      await tasks.reconcileNow();
      editable = false;
      expect(await tasks.setWords(tasks.read().open.single, 'Mine'), isNull);
      expect(notes.byId(note.id)!.body, 'Shared\n☐ Theirs');
    });

    test(
      'a description is added as the lines indented under a new task',
      () async {
        final note = notes.create(body: 'Trip');
        await tasks.reconcileNow();
        later();
        final id = await tasks.add(
          'Book the train',
          noteId: note.id,
          description: 'Two adults\nthe 9:40 from Rossio',
        );
        expect(
          notes.byId(note.id)!.body,
          'Trip\n☐ Book the train\n  Two adults\n  the 9:40 from Rossio',
        );
        expect(tasks.read().byId(id!)!.details?.preview, 'Two adults');
      },
    );

    test('Move takes the task and its description to the end of another '
        'note, keeps its place and picks, and Undo brings it back', () async {
      final from = notes.create(
        body: 'Call with Arjun\n☐ One\n☐ Send the deck\n  New numbers\n☐ Three',
      );
      final to = notes.create(body: 'Work');
      await tasks.reconcileNow();
      final deck = tasks.read().open[1];
      tasks.dot(deck);

      later();
      final result = await tasks.moveTo(deck, to.id);
      expect(result?.id, tasks.read().open[1].id);
      final undo = result?.undo;
      expect(notes.byId(from.id)!.body, 'Call with Arjun\n☐ One\n☐ Three');
      expect(notes.byId(to.id)!.body, 'Work\n☐ Send the deck\n  New numbers');
      final moved = tasks.read().open[1];
      expect(moved.note.id, to.id);
      expect(moved.dotted, isTrue);
      expect(open(), ['One', 'Send the deck', 'Three']);

      later();
      await undo!();
      expect(
        notes.byId(from.id)!.body,
        'Call with Arjun\n☐ One\n☐ Send the deck\n  New numbers\n☐ Three',
      );
      expect(notes.byId(to.id)!.body, 'Work');
      expect(tasks.read().open[1].note.id, from.id);
      expect(tasks.read().open[1].dotted, isTrue);
    });

    test('Move to No note goes to the Tasks note, made on first use', () async {
      notes.create(body: 'Trip\n  ☐ Pack');
      await tasks.reconcileNow();
      later();
      await tasks.moveTo(tasks.read().open.single, null);
      expect(tasks.read().home?.body, 'Tasks\n☐ Pack');
    });

    test(
      'Undo of a move that made the Tasks note takes the note away again',
      () async {
        final trip = notes.create(body: 'Trip\n☐ Pack');
        await tasks.reconcileNow();
        later();
        final moved = await tasks.moveTo(tasks.read().open.single, null);
        expect(tasks.read().home, isNotNull);
        await moved!.undo();
        expect(notes.byId(trip.id)!.body, 'Trip\n☐ Pack');
        expect(
          notes.notes.where((note) => note.body.startsWith('Tasks')),
          isEmpty,
        );
      },
    );

    test('a move to a note gone in the meantime moves nothing', () async {
      final trip = notes.create(body: 'Trip\n☐ Pack');
      final gone = notes.create(body: 'Gone');
      await tasks.reconcileNow();
      notes.delete(gone.id);
      expect(await tasks.moveTo(tasks.read().open.single, gone.id), isNull);
      expect(notes.byId(trip.id)!.body, 'Trip\n☐ Pack');
      expect(tasks.read().home, isNull);
    });

    test('a task with a picture under it, or in a note shared to view only, '
        'does not move', () async {
      final note = notes.create(body: 'Trip\n☐ Pack\n  \uFFFC');
      final other = notes.create(body: 'Other');
      await tasks.reconcileNow();
      final pack = tasks.read().open.single;
      expect(tasks.canMove(pack), isFalse);
      expect(await tasks.moveTo(pack, other.id), isNull);
      expect(notes.byId(note.id)!.body, 'Trip\n☐ Pack\n  \uFFFC');

      editable = false;
      notes.create(body: 'Shared\n☐ Theirs');
      await tasks.reconcileNow();
      final theirs = tasks.read().open.last;
      expect(tasks.canMove(theirs), isFalse);
    });

    test('a picture on the task\'s own line keeps it from moving', () async {
      final note = notes.create(body: 'Trip\n☐ Pack \uFFFC');
      final other = notes.create(body: 'Other');
      await tasks.reconcileNow();
      final pack = tasks.read().open.single;
      expect(tasks.canMove(pack), isFalse);
      expect(await tasks.moveTo(pack, other.id), isNull);
      expect(notes.byId(note.id)!.body, 'Trip\n☐ Pack \uFFFC');
    });
  });

  group('repeating', () {
    final friday = DateTime(2026, 11, 20);

    Future<TaskItem> weekly(
      String body, {
      DateTime? on,
      TaskRepeat? rule,
    }) async {
      final note = notes.create(body: body);
      await tasks.reconcileNow();
      final item = tasks.read().open.singleWhere((i) => i.note.id == note.id);
      final day = on ?? friday;
      tasks.setTime(item, TaskTime(day, 16 * 60, alert: true));
      final entry = tasks.index.byId(item.id)!;
      tasks.index.update(
        entry.copyWith(
          repeat: Stamped(
            rule ?? TaskRepeat.weekly(day),
            clock.millisecondsSinceEpoch,
          ),
        ),
      );
      later();
      return tasks.read().open.singleWhere((i) => i.id == item.id);
    }

    TaskEntry entryOf(TaskItem item) => tasks.index.byId(item.id)!;

    test('ticking early counts for its date and moves to the next, the line '
        'staying empty, and Undo puts it back', () async {
      final item = await weekly('Team\n☐ Send the report');
      final tick = await tasks.tickRepeat(item);

      expect(tick!.day, friday);
      expect(tick.next, DateTime(2026, 11, 27));
      expect(notes.byId(item.note.id)!.body, 'Team\n☐ Send the report');
      expect(entryOf(item).ticks.keys, ['2026-11-20']);
      expect(entryOf(item).time.v!.day, DateTime(2026, 11, 27));
      expect(entryOf(item).doneAt.v, isNull);

      later();
      await tasks.undoTick(item, tick);
      expect(entryOf(item).time.v!.day, friday);
      expect(entryOf(item).ticks['2026-11-20'], isNegative);
      expect(notes.byId(item.note.id)!.body, 'Team\n☐ Send the report');
    });

    test('every box goes through the one tick', () async {
      final item = await weekly('Team\n☐ Send the report');
      expect(await tasks.setDone(item, done: true), isTrue);
      expect(entryOf(item).time.v!.day, DateTime(2026, 11, 27));
      expect(notes.byId(item.note.id)!.body, 'Team\n☐ Send the report');
    });

    test('ticking an overdue one counts for today and goes to the first date '
        'after it; missed dates pass unrecorded', () async {
      final item = await weekly(
        'Home\n☐ Water the plants',
        on: DateTime(2026, 11, 13),
        rule: TaskRepeat.daily(DateTime(2026, 11, 13)),
      );
      final tick = await tasks.tickRepeat(item);
      expect(tick!.day, DateTime(2026, 11, 17));
      expect(tick.next, DateTime(2026, 11, 18));
      expect(entryOf(item).ticks.keys, ['2026-11-17']);
    });

    test(
      'the last date finishes it as any task, and Undo opens it again',
      () async {
        final item = await weekly(
          'Team\n☐ Send the report',
          rule: TaskRepeat.weekly(friday).copyWith(endsOn: friday),
        );
        final tick = await tasks.tickRepeat(item);
        expect(tick!.next, isNull);
        expect(notes.byId(item.note.id)!.body, 'Team\n☑ Send the report');
        expect(tasks.read().done.single.id, item.id);

        later();
        await tasks.undoTick(item, tick);
        expect(notes.byId(item.note.id)!.body, 'Team\n☐ Send the report');
        expect(tasks.read().open.single.id, item.id);
        expect(entryOf(item).doneAt.v, isNull);
        expect(entryOf(item).time.v!.day, friday);
        expect(entryOf(item).ticks['2026-11-20'], isNegative);
      },
    );

    test('Skip moves to the next date without a tick, or an overdue one to '
        'the first date from today; none past the end', () async {
      final item = await weekly('Team\n☐ Send the report');
      expect(tasks.skip(item)!.to, DateTime(2026, 11, 27));
      expect(entryOf(item).ticks, isEmpty);

      final late = await weekly(
        'Home\n☐ Water the plants',
        on: DateTime(2026, 11, 13),
        rule: TaskRepeat.daily(DateTime(2026, 11, 13)),
      );
      expect(tasks.skip(late)!.to, DateTime(2026, 11, 17));

      final last = await weekly(
        'Gym\n☐ Renew the pass',
        rule: TaskRepeat.weekly(friday).copyWith(endsAfter: 1),
      );
      expect(tasks.skip(last), isNull);
    });

    test(
      'a tick written in the note moves the task on and empties its box',
      () async {
        final item = await weekly('Team\n☐ Send the report');
        final note = notes.byId(item.note.id)!;
        notes.updateDocument(note.id, 'Team\n☑ Send the report', const []);
        await tasks.reconcileNow();
        await Future<void>.delayed(Duration.zero);
        await tasks.reconcileNow();

        expect(notes.byId(note.id)!.body, 'Team\n☐ Send the report');
        expect(entryOf(item).time.v!.day, DateTime(2026, 11, 27));
        expect(entryOf(item).ticks.keys, ['2026-11-20']);
        expect(entryOf(item).doneAt.v, isNull);
      },
    );

    test(
      'a moved time keeps the repeat; a time taken away takes it too',
      () async {
        final item = await weekly('Team\n☐ Send the report');
        tasks.setTime(
          item,
          TaskTime(DateTime(2026, 11, 21), 600, alert: false),
        );
        expect(entryOf(item).repeating, TaskRepeat.weekly(friday));
        tasks.setTime(item, null);
        expect(entryOf(item).repeat.v, isNull);
        expect(entryOf(item).time.v, isNull);
      },
    );

    test('the latest tick, and only it, can be taken back from the '
        'Calendar, which puts the task back on that day', () async {
      final item = await weekly('Team\n☐ Send the report');
      await tasks.tickRepeat(item);
      expect(tasks.untickLatest(item, DateTime(2026, 11, 13)), isFalse);
      expect(tasks.untickLatest(item, friday), isTrue);
      expect(entryOf(item).time.v!.day, friday);
      expect(entryOf(item).ticks['2026-11-20'], isNegative);
    });

    test(
      'a note shared to view only can\'t be ticked or skipped by its box',
      () async {
        final item = await weekly('Team\n☐ Send the report');
        editable = false;
        expect(await tasks.tickRepeat(item), isNull);
        expect(tasks.skip(item), isNull);
        expect(entryOf(item).time.v!.day, friday);
      },
    );
  });
  group('a day with no hour', () {
    final friday = DateTime(2026, 11, 20);
    final saturday = DateTime(2026, 11, 21);
    final four = TaskTime(friday, 16 * 60, alert: true);

    Future<TaskItem> taskIn(String body) async {
      final note = notes.create(body: body);
      await tasks.reconcileNow();
      later();
      return tasks.read().open.singleWhere((i) => i.note.id == note.id);
    }

    TaskEntry entryOf(TaskItem item) => tasks.index.byId(item.id)!;

    test('setDay puts it on the day with no hour, and null takes it off '
        'the calendar; Undo puts back each', () async {
      final item = await taskIn('Home\n☐ Water the plants');
      final none = tasks.placeOf(item)!;
      tasks.setDay(item, DateTime(2026, 11, 20, 15, 30));
      expect(entryOf(item).onDay, friday);
      expect(entryOf(item).time.v, isNull);
      expect(entryOf(item).due, (day: friday, time: null));
      expect(none, const TaskPlace());

      later();
      final onFriday = tasks.placeOf(item)!;
      expect(onFriday.day, friday);
      tasks.setDay(item, null);
      expect(entryOf(item).placedDay, isNull);
      expect(entryOf(item).day.v, isNull);

      later();
      tasks.restorePlace(item, onFriday);
      expect(entryOf(item).onDay, friday);
      later();
      tasks.restorePlace(item, none);
      expect(entryOf(item).placedDay, isNull);
    });

    test('removeTime keeps it on its day with its repeat, and Undo gives '
        'the hour back with its alert', () async {
      final item = await taskIn('Team\n☐ Send the report');
      tasks.setWhen(item, four, repeat: TaskRepeat.weekly(friday));
      later();
      final timed = tasks.placeOf(item)!;
      tasks.removeTime(item);
      expect(entryOf(item).time.v, isNull);
      expect(entryOf(item).onDay, friday);
      expect(entryOf(item).repeating, TaskRepeat.weekly(friday));
      final dayOnly = entryOf(item);
      tasks.removeTime(item);
      expect(entryOf(item), dayOnly);

      later();
      tasks.restorePlace(item, timed);
      expect(entryOf(item).time.v, four);
      expect(entryOf(item).onDay, isNull);
      expect(entryOf(item).repeating, TaskRepeat.weekly(friday));
    });

    test('moveToDay keeps the hour and alert of a timed task, and a task '
        'with only a day stays without one', () async {
      final timed = await taskIn('Team\n☐ Send the report');
      tasks.setTime(timed, four);
      later();
      final was = tasks.placeOf(timed)!;
      tasks.moveToDay(timed, saturday);
      expect(entryOf(timed).time.v, TaskTime(saturday, 16 * 60, alert: true));
      later();
      tasks.restorePlace(timed, was);
      expect(entryOf(timed).time.v, four);

      final dayOnly = await taskIn('Home\n☐ Water the plants');
      tasks.setDay(dayOnly, friday);
      later();
      final before = tasks.placeOf(dayOnly)!;
      tasks.moveToDay(dayOnly, saturday);
      expect(entryOf(dayOnly).onDay, saturday);
      expect(entryOf(dayOnly).time.v, isNull);
      later();
      tasks.restorePlace(dayOnly, before);
      expect(entryOf(dayOnly).onDay, friday);
    });

    test('setTime gives a task on a day an hour and clears the day; null '
        'takes it off the calendar, repeat and all', () async {
      final item = await taskIn('Home\n☐ Water the plants');
      tasks.setDay(item, friday, repeat: TaskRepeat.daily(friday));
      expect(entryOf(item).repeating, TaskRepeat.daily(friday));
      later();
      final onDay = tasks.placeOf(item)!;
      tasks.setTime(item, four);
      expect(entryOf(item).time.v, four);
      expect(entryOf(item).day.v, isNull);
      expect(entryOf(item).repeating, TaskRepeat.daily(friday));
      later();
      tasks.restorePlace(item, onDay);
      expect(entryOf(item).onDay, friday);
      expect(entryOf(item).time.v, isNull);

      later();
      tasks.setTime(item, null);
      expect(entryOf(item).placedDay, isNull);
      expect(entryOf(item).day.v, isNull);
      expect(entryOf(item).repeat.v, isNull);
    });

    test('Undo of a task with no date whose old day no longer counts '
        'leaves it with no date, even merged with the record from '
        'before', () async {
      final item = await taskIn('Home\n☐ Water the plants');
      final at = clock.millisecondsSinceEpoch;
      tasks.index.update(
        entryOf(
          item,
        ).copyWith(time: Stamped(null, at), day: Stamped(friday, at - 1)),
      );
      final stale = entryOf(item);
      final before = tasks.placeOf(item)!;
      expect(before, const TaskPlace());
      later();
      tasks.setDay(item, saturday);
      later();
      tasks.restorePlace(item, before);
      expect(entryOf(item).placedDay, isNull);
      expect(entryOf(item).merge(stale).placedDay, isNull);
      expect(stale.merge(entryOf(item)).placedDay, isNull);
    });

    test('Undo of a time given to a task that never had a day writes no '
        'day', () async {
      final item = await taskIn('Home\n☐ Water the plants');
      final before = tasks.placeOf(item)!;
      tasks.setTime(item, four);
      later();
      tasks.restorePlace(item, before);
      expect(entryOf(item).placedDay, isNull);
      expect(entryOf(item).toPayload().keys, isNot(contains('day')));
    });

    test('setDay with keepRepeat off takes the repeat given, none for one '
        'day', () async {
      final item = await taskIn('Home\n☐ Water the plants');
      tasks.setDay(item, friday, repeat: TaskRepeat.daily(friday));
      later();
      tasks.setDay(item, saturday, keepRepeat: false);
      expect(entryOf(item).onDay, saturday);
      expect(entryOf(item).repeat.v, isNull);
    });

    test('a task added with a day and no time sits on that day', () async {
      final id = await tasks.add('Pay rent', day: friday);
      expect(tasks.index.byId(id!)!.onDay, friday);
      expect(tasks.index.byId(id)!.time.v, isNull);
    });

    group('repeating', () {
      Future<TaskItem> daily(String body, {DateTime? on}) async {
        final item = await taskIn(body);
        final day = on ?? friday;
        tasks.setDay(item, day, repeat: TaskRepeat.daily(day));
        later();
        return tasks.read().open.singleWhere((i) => i.id == item.id);
      }

      test(
        'a tick moves the day on with no hour, and Undo puts it back',
        () async {
          final item = await daily('Home\n☐ Water the plants');
          final tick = await tasks.tickRepeat(item);
          expect(tick!.day, friday);
          expect(tick.next, saturday);
          expect(entryOf(item).onDay, saturday);
          expect(entryOf(item).time.v, isNull);
          expect(entryOf(item).ticks.keys, ['2026-11-20']);

          later();
          await tasks.undoTick(item, tick);
          expect(entryOf(item).onDay, friday);
          expect(entryOf(item).time.v, isNull);
          expect(entryOf(item).ticks['2026-11-20'], isNegative);
        },
      );

      test(
        'skip moves the day on with no hour, and Undo puts it back',
        () async {
          final item = await daily('Home\n☐ Water the plants');
          final skipped = tasks.skip(item)!;
          expect(skipped.to, saturday);
          expect(entryOf(item).onDay, saturday);
          expect(entryOf(item).ticks, isEmpty);
          later();
          tasks.restorePlace(item, skipped.from);
          expect(entryOf(item).onDay, friday);
          expect(entryOf(item).repeating, TaskRepeat.daily(friday));
        },
      );

      test('the latest tick can be taken back, which puts it back on that '
          'day with no hour', () async {
        final item = await daily('Home\n☐ Water the plants');
        await tasks.tickRepeat(item);
        later();
        expect(tasks.untickLatest(item, DateTime(2026, 11, 19)), isFalse);
        expect(tasks.untickLatest(item, friday), isTrue);
        expect(entryOf(item).onDay, friday);
        expect(entryOf(item).time.v, isNull);
        expect(entryOf(item).ticks['2026-11-20'], isNegative);
      });

      test(
        'a tick written in the note moves the day on and empties its box',
        () async {
          final item = await daily('Home\n☐ Water the plants');
          notes.updateDocument(
            item.note.id,
            'Home\n☑ Water the plants',
            const [],
          );
          await tasks.reconcileNow();
          await Future<void>.delayed(Duration.zero);
          await tasks.reconcileNow();
          expect(notes.byId(item.note.id)!.body, 'Home\n☐ Water the plants');
          expect(entryOf(item).onDay, saturday);
          expect(entryOf(item).ticks.keys, ['2026-11-20']);
        },
      );
    });
  });
}
