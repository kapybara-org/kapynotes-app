import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/crdt/note_doc.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_lines.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'task-board-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  late DateTime clock;
  late TaskIndex index;
  late Map<String, NoteDoc> docs;
  late List<Note> notes;

  setUp(() {
    clock = DateTime(2026, 11, 17, 9);
    index = TaskIndex(_MemoryStore(), now: () => clock);
    docs = {};
    notes = [];
  });

  Note note(
    String id,
    String body, {
    DateTime? archivedAt,
    DateTime? hiddenAt,
    DateTime? createdAt,
  }) {
    final made = Note(
      id: id,
      body: body,
      createdAt: createdAt ?? DateTime(2026, 11, 1),
      updatedAt: DateTime(2026, 11, 1),
      archivedAt: archivedAt,
      hiddenAt: hiddenAt,
    );
    final doc = docs[id] ??= NoteDoc(replica: 'aaaaaaaaaaaa');
    doc.reconcile(
      body: body,
      formats: const [],
      attachments: const [],
      createdAt: made.createdAt,
    );
    index.reconcileNote(id, doc, idFor: (anchor) => '$id:$anchor');
    notes.removeWhere((n) => n.id == id);
    notes.add(made);
    return made;
  }

  TaskBoard read() => TaskBoard.read(
    entries: index.entries,
    notes: notes,
    docOf: (id) => docs[id],
  );

  List<String> words(List<TaskItem> items) => [for (final i in items) i.words];

  test('a task whose line is drawn as code is on neither list', () {
    note('a', 'Trip\n☐ Book tickets\n☑ Pack bags\n☐ Call Ana');
    note('a', 'Trip\n```\n☐ Book tickets\n☑ Pack bags\n☐ Call Ana');
    note('a', 'Trip\n```\n☐ Book tickets\n☑ Pack bags\n```\n☐ Call Ana');
    final board = read();
    expect(words(board.open), ['Call Ana']);
    expect(board.done, isEmpty);
    note('a', 'Trip\n☐ Book tickets\n☑ Pack bags\n```\n☐ Call Ana');
    expect(words(read().open), ['Book tickets']);
  });

  test('the list keeps the order tasks were added in, across notes', () {
    note('a', 'Trip\n☐ Book flights\n☐ Learn phrases');
    clock = clock.add(const Duration(minutes: 1));
    note('b', 'Car\n- [ ] Call the garage');
    clock = clock.add(const Duration(minutes: 1));
    note('a', 'Trip\n☐ Book flights\n☐ Learn phrases\n☐ Pack');

    expect(words(read().open), [
      'Book flights',
      'Learn phrases',
      'Call the garage',
      'Pack',
    ]);
  });

  test('a task that went back in at the end sits there', () {
    note('a', 'Trip\n☐ Book flights\n☐ Learn phrases');
    final first = read().open.first;
    clock = clock.add(const Duration(hours: 1));
    index.update(first.entry.copyWith(enteredAt: clock.millisecondsSinceEpoch));

    expect(words(read().open), ['Learn phrases', 'Book flights']);
  });

  test('done is newest first, and counts by day', () {
    note('a', 'Trip\n☐ One\n☐ Two\n☐ Three');
    clock = DateTime(2026, 11, 16, 20);
    note('a', 'Trip\n☑ One\n☐ Two\n☐ Three');
    clock = DateTime(2026, 11, 17, 10);
    note('a', 'Trip\n☑ One\n☑ Two\n☐ Three');

    final board = read();
    expect(words(board.done), ['Two', 'One']);
    expect(words(board.open), ['Three']);
    expect(board.doneSince(DateTime(2026, 11, 17)), 1);
  });

  test('archived, hidden and dismissed tasks are left out', () {
    note('a', 'Trip\n☐ Book flights');
    note('b', 'Old\n☐ Archived task', archivedAt: DateTime(2026, 11, 2));
    note('c', 'Secret\n☐ Hidden task', hiddenAt: DateTime(2026, 11, 2));
    note('d', 'Shop\n☐ Dismissed task');
    final dismissed = read().open.firstWhere((i) => i.note.id == 'd');
    index.update(dismissed.entry.copyWith(dismissed: const Stamped(true, 1)));

    expect(words(read().open), ['Book flights']);
  });

  test('the oldest of my notes called Tasks holds tasks with no note', () {
    note('new', 'Tasks\n☐ Later', createdAt: DateTime(2026, 11, 10));
    note('old', 'Tasks\n☐ Earlier', createdAt: DateTime(2026, 11, 3));
    note('other', 'Trip\n☐ Book flights');

    final board = read();
    expect(board.home?.id, 'old');
    expect(
      [for (final item in board.open) board.isHome(item)],
      [false, true, false],
    );
  });

  test('a filter narrows the list to one note', () {
    note('a', 'Trip\n☐ Book flights');
    note('b', 'Car\n☐ Call the garage');

    expect(words(read().openIn('b')), ['Call the garage']);
  });

  test('a smaller task inside the details has no row of its own', () {
    note('a', 'Trip\n☐ Parent\n  ☐ Child\n  ☑ Finished\n☐ Sibling');

    final board = read();
    expect(words(board.open), ['Parent', 'Sibling']);
    expect(board.open.first.groupTotal, 3);
    expect(board.open.first.groupDone, 1);
  });

  test('halving finds the line a scan of every line found', () {
    int scanned(NoteDoc doc, List<TaskLine> lines, String anchor) {
      final parsed = parseAnchor(anchor);
      if (parsed == null || !doc.knows(parsed)) return -1;
      final offset = doc.lineOffsetOf(parsed);
      if (offset == null) return -1;
      return lines.indexWhere((l) => l.start <= offset && offset <= l.end);
    }

    // Every character any version held, and every task's record, checked
    // against every version: the same words on several lines, lines added
    // above, taken out, emptied, edited and ticked.
    final anchors = <String>{'zzzzzzzzzzzz:1', 'not an anchor'};
    final versions = [
      'Errands\n☐ Milk\n\n☐ Milk\n  ☐ Milk\n  for the cake\n\n\n- [ ] Milk\n☐ Bread',
      'Top\n\nErrands\n☐ Milk\n\n☐ Milk\n\n  ☐ Milk\n  for the cake\n\n\n- [ ] Milk\n☐ Bread',
      'Top\n\nErrands\n☐ Milk\n\n\n  ☐ Milk\n  for the cake\n\n\n- [ ] Milk\n☐ Bread rolls',
      'Top\n\nErrands\n☑ Milk\n\n\n  ☐ Milk\n\n\n\n- [x] Milk\n☐ Bread rolls',
      '\n\nErrands\n☐ Bread rolls\n\n',
    ];
    var found = 0;
    for (var version = 0; version < versions.length; version++) {
      note('list', versions[version]);
      final doc = docs['list']!;
      expect(doc.text, versions[version]);
      for (var offset = 1; offset <= doc.text.length; offset++) {
        anchors.add(doc.anchorAt(offset).id!.key);
      }
      anchors.addAll([for (final entry in index.entries) entry.anchor]);
      final lines = taskLines(doc.text);
      for (final anchor in anchors) {
        final line = taskLineIndex(doc, lines, anchor);
        expect(
          line,
          scanned(doc, lines, anchor),
          reason: '$anchor in version $version',
        );
        if (line >= 0) found++;
      }
    }
    expect(found, greaterThan(100));
  });

  test('reading one note of many tasks takes time in step with its size', () {
    TaskBoard Function() reader(int tasks) {
      final big = note(
        'big$tasks',
        [
          'Big list',
          for (var i = 0; i < tasks; i++) ...['☐ Task $i', '  A detail for $i'],
        ].join('\n'),
      );
      final entries = [
        for (final entry in index.entries)
          if (entry.noteId == big.id) entry,
      ];
      return () => TaskBoard.read(
        entries: entries,
        notes: [big],
        docOf: (id) => docs[id],
      );
    }

    int took(TaskBoard Function() read) {
      final watch = Stopwatch()..start();
      read();
      return watch.elapsedMicroseconds;
    }

    final small = reader(100);
    final large = reader(800);
    expect(small().open, hasLength(100));
    expect(large().open, hasLength(800));

    // The fastest of many reads of each, taken in turns: by the last rounds
    // the compiler has optimised both, a busy machine slows both alike, and
    // a read it interrupted doesn't count. Twice linear growth still passes;
    // a board that scans the note for every task takes about 64 times as long.
    var fastSmall = 1 << 40;
    var fastLarge = 1 << 40;
    for (var round = 0; round < 20; round++) {
      fastSmall = math.min(fastSmall, took(small));
      fastLarge = math.min(fastLarge, took(large));
    }
    expect(
      fastLarge,
      lessThan(fastSmall * 32),
      reason:
          'eight times the tasks took ${fastLarge / fastSmall} times as long',
    );
  });

  group('with a memo (KAP-518)', () {
    late Map<String, int> versions;
    late List<String> asked;
    late TaskBoardMemo memo;

    setUp(() {
      versions = {};
      asked = [];
      memo = TaskBoardMemo((id) => versions[id] ?? 0);
    });

    TaskBoard readKept() => TaskBoard.read(
      entries: index.entries,
      notes: notes,
      docOf: (id) {
        asked.add(id);
        return docs[id];
      },
      memo: memo,
    );

    List<String> readAgain() {
      asked.clear();
      return words(readKept().open);
    }

    test('typing in one note reads that note alone', () {
      note('a', 'Trip\n☐ Book flights\n☐ Pack');
      note('b', 'Car\n☐ Call the garage');
      note('c', 'No tasks here');
      expect(readAgain(), ['Book flights', 'Pack', 'Call the garage']);
      expect(asked, unorderedEquals(['a', 'b']));

      expect(readAgain(), ['Book flights', 'Pack', 'Call the garage']);
      expect(asked, isEmpty);

      note('a', 'Trip\n☐ Book flights now\n☐ Pack');
      expect(readAgain(), ['Book flights now', 'Pack', 'Call the garage']);
      expect(asked, ['a']);
    });

    test('reads a note again when its document or its tasks change', () {
      note('a', 'Trip\n☐ Book flights');
      note('b', 'Car\n☐ Call the garage');
      readAgain();

      docs['b']!.reconcile(
        body: 'Car\n☐ Call the garage today',
        formats: const [],
        attachments: const [],
        createdAt: notes.last.createdAt,
      );
      versions['b'] = 1;
      expect(readAgain(), ['Book flights', 'Call the garage today']);
      expect(asked, ['b']);

      final entry = index.entries.firstWhere((e) => e.noteId == 'a');
      index.update(entry.copyWith(dot: Stamped(true, 1)));
      asked.clear();
      expect(readKept().open.first.dotted, isTrue);
      expect(asked, ['a']);
    });

    test('forgets a note that is gone or archived', () {
      note('a', 'Trip\n☐ Book flights');
      note('b', 'Car\n☐ Call the garage');
      readAgain();
      note('b', 'Car\n☐ Call the garage', archivedAt: DateTime(2026, 11, 2));
      expect(readAgain(), ['Book flights']);
      notes.removeWhere((n) => n.id == 'a');
      expect(readAgain(), isEmpty);
    });
  });

  group('listsAsNote (KAP-562)', () {
    Note plain(String id, String body, {DateTime? createdAt}) => Note(
      id: id,
      body: body,
      createdAt: createdAt ?? DateTime(2026, 11, 1),
      updatedAt: DateTime(2026, 11, 1),
    );

    test('leaves out the note new tasks go into while it holds only tasks', () {
      final home = plain(
        'home',
        'Tasks\n☐ Call Arjun\n  Ring after lunch\n\n☐ Pay rent',
      );
      final other = plain('other', 'Groceries');
      final lists = TaskBoard.listsAsNote([home, other]);
      expect(lists(home), isFalse);
      expect(lists(other), isTrue);
    });

    test('lists it once the person has written their own words in it', () {
      final home = plain('home', 'Tasks\n☐ Call Arjun\nRemember the keys');
      expect(TaskBoard.listsAsNote([home])(home), isTrue);
    });

    test('lists a note called Tasks that holds no tasks', () {
      final mine = plain(
        'mine',
        'Tasks\nCall the plumber about the leak\nPassport renewal: bring 2 photos',
      );
      expect(TaskBoard.listsAsNote([mine])(mine), isTrue);
    });
  });
}
