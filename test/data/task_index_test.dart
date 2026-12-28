import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/crdt/note_doc.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/data/task_repeat.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'task-index-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const noteId = '0195f0d0-1111-4222-8333-444455556666';

void write(NoteDoc doc, String body) => doc.reconcile(
  body: body,
  formats: const [],
  attachments: const [],
  createdAt: DateTime.utc(2026, 11, 1),
);

String idFor(String anchor) => 'id:$anchor';

void main() {
  late _MemoryStore store;
  late DateTime clock;
  late TaskIndex index;
  late NoteDoc doc;

  setUp(() {
    store = _MemoryStore();
    clock = DateTime.utc(2026, 11, 17, 9);
    index = TaskIndex(store, now: () => clock);
    doc = NoteDoc(replica: 'aaaaaaaaaaaa');
  });

  void reconcile() => index.reconcileNote(noteId, doc, idFor: idFor);

  TaskEntry entryWhoseLineReads(String words) {
    final lines = taskLines(doc.text);
    for (final entry in index.entries) {
      final offset = doc.lineOffsetOf(parseAnchor(entry.anchor)!)!;
      final line = lines.firstWhere(
        (l) => l.start <= offset && offset <= l.end,
      );
      if (doc.text.substring(line.textStart, line.end) == words) return entry;
    }
    throw StateError('no task reads $words');
  }

  group('checklist lines', () {
    test(
      'both styles count, ticked or not, and only with words after the box',
      () {
        const text = '''Groceries
☐ Milk
☑ Bread
- [ ] Eggs
  * [x] Butter
☐
- [ ]  
- not a task
[ ] not one either''';
        final lines = taskLines(text);
        expect(
          [for (final l in lines) text.substring(l.textStart, l.end)],
          ['Milk', 'Bread', 'Eggs', 'Butter'],
        );
        expect([for (final l in lines) l.done], [false, true, false, true]);
      },
    );
  });

  group('reconcile', () {
    test(
      'an open line joins the end of the list in reading order; a ticked one does not',
      () {
        write(doc, '☐ First\n☑ Already done\n- [ ] Second');
        reconcile();

        final entries = index.entries.toList()
          ..sort((a, b) => a.position.compareTo(b.position));
        expect(entries, hasLength(2));
        expect(entries.first, entryWhoseLineReads('First'));
        expect(entries.last, entryWhoseLineReads('Second'));
        expect(entries.first.addedAt, clock.millisecondsSinceEpoch);
        expect(entries.first.enteredAt, 0, reason: 'never gone back in');
        expect(entries.first.words.v, wordsDigest('First'));
        expect(entries.first.id, idFor(entries.first.anchor));
        expect(index.owed, hasLength(2));
      },
    );

    test(
      'ticking and unticking in either style keeps the task and stamps when it was done',
      () {
        write(doc, '☐ Glyph\n- [ ] Markdown');
        reconcile();
        final ids = index.entries.map((e) => e.id).toSet();

        clock = clock.add(const Duration(hours: 1));
        write(doc, '☑ Glyph\n- [ ] Markdown');
        write(doc, '☑ Glyph\n- [x] Markdown');
        reconcile();
        expect(index.entries.map((e) => e.id).toSet(), ids);
        for (final entry in index.entries) {
          expect(entry.doneAt.v, clock.millisecondsSinceEpoch);
        }

        clock = clock.add(const Duration(hours: 1));
        write(doc, '☐ Glyph\n- [x] Markdown');
        reconcile();
        expect(
          entryWhoseLineReads('Glyph').doneAt,
          Stamped<int?>(null, clock.millisecondsSinceEpoch),
        );
        expect(entryWhoseLineReads('Markdown').doneAt.v, isNotNull);
      },
    );

    test('rewriting the words the task is anchored to keeps the task', () {
      write(doc, '☐ Call the bank\n☐ Pay rent');
      reconcile();
      final before = entryWhoseLineReads('Call the bank');

      write(doc, '☐ Email the bank\n☐ Pay rent');
      reconcile();
      expect(entryWhoseLineReads('Email the bank').id, before.id);
      expect(index.entries, hasLength(2));
    });

    test(
      'a deleted line takes its task with it, and an edit elsewhere changes nothing',
      () {
        write(doc, 'Plan\n☐ Alpha\n☐ Bravo\n☐ Charlie');
        reconcile();
        final alpha = entryWhoseLineReads('Alpha');
        final charlie = entryWhoseLineReads('Charlie');

        write(doc, 'Plan\n☐ Alpha\n☐ Charlie');
        reconcile();
        write(doc, 'Plan for today\n☐ Alpha\n☐ Charlie');
        reconcile();
        expect(index.entries.map((e) => e.id).toSet(), {alpha.id, charlie.id});
        expect(entryWhoseLineReads('Alpha'), alpha);
        expect(index.owed.where((o) => o.entry == null), hasLength(1));
      },
    );

    test('a line merged into the one above is no longer its own task', () {
      write(doc, '☐ Alpha\n☐ Bravo');
      reconcile();
      final alpha = entryWhoseLineReads('Alpha');

      write(doc, '☐ AlphaBravo');
      reconcile();
      expect(index.entries.map((e) => e.id), [alpha.id]);
    });

    test(
      'a task whose anchor went with a rewritten stretch finds its line again by its words',
      () {
        write(doc, '☐ Alpha\n☐ Bravo\n☐ Charlie');
        reconcile();
        final bravo = entryWhoseLineReads('Bravo');
        index.update(
          bravo.copyWith(dot: Stamped(true, clock.millisecondsSinceEpoch)),
        );

        // Ticked in two places at once, as an offline edit reaches the
        // document: one contiguous replacement from the first box to the last,
        // which takes Bravo's anchor and its newlines with it.
        write(doc, '☑ Alpha\n☐ Bravo\n☑ Charlie');
        reconcile();

        final found = entryWhoseLineReads('Bravo');
        expect(found.id, isNot(bravo.id));
        expect(found.dot.v, isTrue);
        expect(found.addedAt, bravo.addedAt);
        expect(index.byId(bravo.id), isNull);
        expect(index.entries, hasLength(3));
      },
    );

    test('a line that stops being a checklist line stops being a task', () {
      write(doc, '☐ Alpha');
      reconcile();
      write(doc, 'Alpha');
      reconcile();
      expect(index.entries, isEmpty);
    });

    test('two records for one line become the older, with both histories', () {
      write(doc, '☐ Alpha');
      reconcile();
      final original = index.entries.single;
      // Another device met the line after its first word was retyped, before
      // it saw this record, and wrote its own under the new anchor.
      write(doc, '☐ Zalpha');
      final lines = taskLines(doc.text);
      final latecomer = TaskEntry(
        id: 'id:other',
        noteId: noteId,
        anchor: anchorKey(doc, lines.single),
        words: Stamped(wordsDigest('Zalpha'), original.addedAt + 5000),
        addedAt: original.addedAt + 5000,
        dot: Stamped(true, original.addedAt + 6000),
      );
      // Taken from the server, so not owed by this device.
      index.applyRemote(latecomer, original.addedAt + 6000);
      reconcile();

      final kept = index.entries.single;
      expect(kept.id, original.id);
      expect(kept.dot.v, isTrue);
      expect(kept.addedAt, original.addedAt);
      expect(index.owed.map((o) => o.id).toSet(), {original.id, 'id:other'});
    });

    test('a record whose anchor has not arrived yet is left alone', () {
      write(doc, '☐ Alpha');
      reconcile();
      final stranger = TaskEntry(
        id: 'id:x',
        noteId: noteId,
        anchor: 'bbbbbbbbbbbb:7',
        words: const Stamped('0000000000000000', 1),
        addedAt: 1,
      );
      index.applyRemote(stranger, 1);
      reconcile();
      expect(index.byId('id:x'), stranger);
    });

    test('a note that is gone takes every task with it', () {
      write(doc, '☐ Alpha\n☐ Bravo');
      reconcile();
      index.forgetNote(noteId);
      expect(index.entries, isEmpty);
      expect(index.owed.every((o) => o.entry == null), isTrue);
    });
  });

  group('a line drawn as code', () {
    final nine = TaskTime(DateTime(2026, 11, 20), 9 * 60, alert: true);

    /// What sync would have done by now: every record sent and taken.
    void settle() {
      for (final owed in index.owed.toList()) {
        index.acknowledge(owed.id, owed.updatedAt);
      }
    }

    test('a fence typed above a list and left open keeps every task as it '
        'was, date and all, and closing it brings them back', () {
      write(doc, 'Trip\n- [ ] Book tickets\n- [ ] Pack bags');
      reconcile();
      final t = clock.millisecondsSinceEpoch;
      index.update(
        entryWhoseLineReads('Book tickets').copyWith(
          time: Stamped(nine, t),
          repeat: Stamped(TaskRepeat.daily(nine.day), t),
          dot: Stamped(true, t),
        ),
      );
      settle();
      final before = index.entries.toSet();

      clock = clock.add(const Duration(minutes: 1));
      write(doc, 'Trip\n```\n- [ ] Book tickets\n- [ ] Pack bags');
      reconcile();
      write(doc, 'Trip\n```\n- [ ] Book tickets\n- [x] Pack bags');
      reconcile();
      expect(taskLines(doc.text), isEmpty);
      expect(index.entries.toSet(), before, reason: 'untouched, tick and all');
      expect(
        index.owed,
        isEmpty,
        reason: 'nothing to sync: no write, no stone',
      );

      clock = clock.add(const Duration(minutes: 1));
      write(doc, 'Trip\n```\n- [ ] Book tickets\n- [ ] Pack bags');
      write(
        doc,
        'Trip\n```\nopen trip.pdf\n- [ ] Book tickets\n- [ ] Pack bags',
      );
      reconcile();
      write(
        doc,
        'Trip\n```\nopen trip.pdf\n```\n- [ ] Book tickets\n'
        '- [ ] Pack bags',
      );
      reconcile();
      final book = entryWhoseLineReads('Book tickets');
      expect(book.time.v, nine);
      expect(book.repeat.v, TaskRepeat.daily(nine.day));
      expect(book.dot.v, isTrue);
      expect(index.entries.toSet(), before);
      expect(index.owed, isEmpty);
    });

    test('a list fenced in on both sides is text until the fences go', () {
      write(doc, 'Trip\n- [ ] Book tickets');
      reconcile();
      index.update(
        index.entries.single.copyWith(
          time: Stamped(nine, clock.millisecondsSinceEpoch),
        ),
      );
      settle();
      final kept = index.entries.single;

      write(doc, 'Trip\n~~~\n- [ ] Book tickets');
      reconcile();
      write(doc, 'Trip\n~~~\n- [ ] Book tickets\n~~~');
      reconcile();
      expect(taskLines(doc.text), isEmpty);
      expect(index.entries.single, kept);

      write(doc, 'Trip\n~~~\n- [ ] Book tickets');
      reconcile();
      write(doc, 'Trip\n- [ ] Book tickets');
      reconcile();
      expect(entryWhoseLineReads('Book tickets'), kept);
      expect(index.owed, isEmpty);
    });

    test('a line rewritten into code in one edit waits there too, and finds '
        'its line by its words when it comes out', () {
      write(doc, 'Trip\n- [ ] Book tickets');
      reconcile();
      index.update(
        index.entries.single.copyWith(
          time: Stamped(nine, clock.millisecondsSinceEpoch),
        ),
      );
      settle();
      final kept = index.entries.single;

      // Pasted over the line, fences and all: its anchor goes with it.
      write(doc, 'Trip\n```\n- [ ] Book tickets\n```');
      reconcile();
      expect(index.entries.single, kept);
      expect(index.owed, isEmpty);

      write(doc, 'Trip\nBook tickets\n- [ ] Book tickets');
      reconcile();
      final back = entryWhoseLineReads('Book tickets');
      expect(back.time.v, nine);
      expect(back.addedAt, kept.addedAt);
      expect(index.entries, hasLength(1));
    });

    test('a checklist line in code gets no record, wherever the code is', () {
      for (final body in [
        'Setup\n```\n- [ ] npm install\n```',
        'Setup\n```sh\n- [ ] never closed',
        'Setup\n- Steps\n  ```\n  ☐ in a list item\n  ```',
        'Setup\n\n    - [ ] indented as code',
      ]) {
        final fresh = NoteDoc(replica: 'aaaaaaaaaaaa');
        write(fresh, body);
        index.reconcileNote(noteId, fresh, idFor: idFor);
        expect(index.entries, isEmpty, reason: body);
        expect(readTaskLines(fresh.text).inCode, hasLength(1), reason: body);
      }
    });

    test('a record an older build made for a line in code is kept as it '
        'came, and shows nowhere', () {
      write(doc, 'Setup\n```\n- [ ] npm install\n```');
      reconcile();
      final line = readTaskLines(doc.text).inCode.single;
      final anchor = anchorKey(doc, line);
      final theirs = TaskEntry(
        id: idFor(anchor),
        noteId: noteId,
        anchor: anchor,
        words: Stamped(wordsDigest('npm install'), 5),
        addedAt: 5,
        time: Stamped(nine, 5),
      );
      index.applyRemote(theirs, 5);
      reconcile();
      reconcile();
      expect(index.byId(theirs.id), theirs);
      expect(index.owed, isEmpty, reason: 'never deleted, so never sent back');
      expect(taskLines(doc.text), isEmpty);

      write(doc, 'Setup\n```\n- [ ] npm install');
      reconcile();
      write(doc, 'Setup\n- [ ] npm install');
      reconcile();
      expect(entryWhoseLineReads('npm install').id, theirs.id);
      expect(entryWhoseLineReads('npm install').time.v, nine);
    });

    test('a task that waits for a line in code goes once that line goes', () {
      write(doc, 'Plan\n- [ ] Alpha\n```\n- [ ] Alpha\n```');
      reconcile();
      expect(index.entries, hasLength(1));
      write(doc, 'Plan\n```\n- [ ] Alpha\n```');
      reconcile();
      expect(taskLines(doc.text), isEmpty);
      write(doc, 'Plan\n```\n```');
      reconcile();
      expect(index.entries, isEmpty);
    });
  });

  group('merge', () {
    TaskEntry base({Map<String, Object?> extra = const {}}) => TaskEntry(
      id: 'id',
      noteId: noteId,
      anchor: 'aaaaaaaaaaaa:3',
      words: const Stamped('0000000000000000', 100),
      addedAt: 100,
      extra: extra,
    );

    test('field by field, the same whichever side merges', () {
      final phone = base().copyWith(
        dot: const Stamped(true, 200),
        enteredAt: 300,
        touchedAt: 300,
      );
      final laptop = base().copyWith(
        doneAt: const Stamped(250, 250),
        doNow: const Stamped(true, 240),
        touchedAt: 260,
      );
      final a = phone.merge(laptop);
      final b = laptop.merge(phone);
      expect(a, b);
      expect(a.dot.v, isTrue);
      expect(a.doneAt.v, 250);
      expect(a.doNow.v, isTrue);
      expect(a.enteredAt, 300);
      expect(a.touchedAt, 300);

      final tie = base().copyWith(dot: const Stamped(false, 200));
      expect(phone.merge(tie).dot, tie.merge(phone).dot);
    });

    test(
      'one task cycled on two devices ends in the later device\'s step, with '
      'its dot and Do now agreeing',
      () {
        final picked = base().copyWith(
          dot: const Stamped(true, 200),
          touchedAt: 200,
        );
        final doNowLater = picked.copyWith(
          dot: const Stamped(true, 300),
          doNow: const Stamped(true, 300),
          touchedAt: 300,
        );
        final clearedLater = doNowLater.copyWith(
          dot: const Stamped(false, 400),
          doNow: const Stamped(false, 400),
          touchedAt: 400,
        );

        // A device that only picked, against one that went on to Do now.
        expect(picked.merge(doNowLater), doNowLater.merge(picked));
        expect(picked.merge(doNowLater).doNow.v, isTrue);
        expect(picked.merge(doNowLater).dot.v, isTrue);

        // A clear after both beats a pick and a Do now it has not seen.
        final merged = picked.merge(doNowLater).merge(clearedLater);
        expect(merged, clearedLater.merge(doNowLater).merge(picked));
        expect(merged.dot.v, isFalse);
        expect(merged.doNow.v, isFalse);

        // A pick made after a clear on another device keeps the pick only.
        final pickedAfter = clearedLater.copyWith(
          dot: const Stamped(true, 500),
          touchedAt: 500,
        );
        final both = clearedLater.merge(pickedAfter);
        expect(both, pickedAfter.merge(clearedLater));
        expect(both.dot.v, isTrue);
        expect(both.doNow.v, isFalse);
      },
    );

    test(
      'keeps fields a later build wrote, through a round trip and a merge',
      () {
        final later = base(extra: {'snoozeUntil': 9});
        final payload = later.toPayload();
        final read = TaskEntry.fromPayload('id', payload)!;
        expect(read.extra, {'snoozeUntil': 9});
        expect(base().merge(read).toPayload()['snoozeUntil'], 9);
        expect(TaskEntry.fromPayload('id', {...payload, 'dot': true}), isNull);
      },
    );

    group('time', () {
      // Real stamps: thirteen digits, as every one since 2001 is.
      const t1 = 1764500000000;
      const t2 = 1764500060000;
      final nine = TaskTime(DateTime(2026, 12, 1), 9 * 60, alert: true);
      final six = TaskTime(DateTime(2026, 12, 2), 18 * 60 + 30, alert: false);

      test('is left out until a task first has one', () {
        expect(base().toPayload().containsKey('time'), isFalse);
        expect(TaskEntry.fromPayload('id', base().toPayload())!.time.v, isNull);
      });

      test('round-trips with its stamp first', () {
        final timed = base().copyWith(time: Stamped(nine, t1));
        final payload = timed.toPayload();
        expect(
          jsonEncode(payload['time']),
          '{"at":$t1,"v":{"day":"2026-12-01","minute":540,"alert":true}}',
        );
        final read = TaskEntry.fromPayload('id', payload)!;
        expect(read.time, Stamped<TaskTime?>(nine, t1));
        expect(read.time.v!.start, DateTime(2026, 12, 1, 9));
        expect(read.extra, isEmpty);
        expect(read, timed);
      });

      test('a time without an alert reads back without one', () {
        final quiet = base().copyWith(time: Stamped(six, t1));
        final read = TaskEntry.fromPayload('id', quiet.toPayload())!;
        expect(read.time.v!.alert, isFalse);
        expect(read.time.v, isNot(TaskTime(six.day, six.minute, alert: true)));
      });

      test('the later edit wins either way round, a removal included', () {
        final set = base().copyWith(time: Stamped(nine, t1));
        final moved = base().copyWith(time: Stamped(six, t2));
        expect(set.merge(moved).time.v, six);
        expect(moved.merge(set).time.v, six);

        final rings = base().copyWith(
          time: Stamped(TaskTime(six.day, six.minute, alert: true), t2 + 1),
        );
        expect(moved.merge(rings).time.v!.alert, isTrue);
        expect(rings.merge(moved).time.v!.alert, isTrue);

        final removed = base().copyWith(
          time: const Stamped<TaskTime?>(null, t2),
        );
        expect(set.merge(removed).time.v, isNull);
        expect(removed.merge(set).time.v, isNull);
        expect(
          TaskEntry.fromPayload('id', removed.toPayload())!.time,
          const Stamped<TaskTime?>(null, t2),
        );
      });

      test('an older build that only keeps it keeps the later edit', () {
        // Builds from 1.31.0 to 1.35 hold the field in extra and merge it as
        // text: the greater JSON wins.
        final older = Stamped<TaskTime?>(six, t1);
        final newer = Stamped<TaskTime?>(nine, t2);
        Map<String, Object?> kept(Stamped<TaskTime?> time) => {
          'time': jsonDecode(
            jsonEncode(time.toJsonStampFirst((t) => t?.toJson())),
          ),
        };
        expect(mergeExtra(kept(older), kept(newer)), kept(newer));
        expect(mergeExtra(kept(newer), kept(older)), kept(newer));
        final removed = kept(const Stamped<TaskTime?>(null, t2));
        expect(mergeExtra(kept(older), removed), removed);
        expect(mergeExtra(removed, kept(older)), removed);
      });

      test('one this build cannot read stays as it came', () {
        for (final odd in <Object?>[
          {
            'at': t1,
            'v': {'day': '2026-02-30', 'minute': 60},
          },
          {
            'at': t1,
            'v': {'day': '2026-12-01', 'minute': 1440},
          },
          {
            'at': t1,
            'v': {'day': '2026-12-01', 'minute': -1},
          },
          {
            'at': t1,
            'v': {'day': '2026-12-01'},
          },
          {
            'at': t1,
            'v': {'day': '2026-12-01', 'minute': 540},
          },
          {
            'at': t1,
            'v': {'day': '2026-12-01', 'minute': 540, 'alert': 'yes'},
          },
          {'at': '1', 'v': null},
          {'at': t1},
          'soon',
        ]) {
          final read = TaskEntry.fromPayload('id', {
            ...base().toPayload(),
            'time': odd,
          });
          expect(read, isNotNull, reason: '$odd');
          expect(read!.time.v, isNull, reason: '$odd');
          expect(read.toPayload()['time'], odd, reason: '$odd');
        }
      });
    });
  });

  group('sync bookkeeping', () {
    test('an acknowledgement for an older write leaves the newer one owed', () {
      write(doc, '☐ Alpha');
      reconcile();
      final sent = index.owed.single;
      clock = clock.add(const Duration(seconds: 1));
      index.update(
        sent.entry!.copyWith(dot: Stamped(true, clock.millisecondsSinceEpoch)),
      );
      index.acknowledge(sent.id, sent.updatedAt);
      expect(index.owed, hasLength(1));
      index.acknowledge(sent.id, index.owed.single.updatedAt);
      expect(index.owed, isEmpty);
    });

    test(
      'a newer server copy merges into an owed one, which then outranks it',
      () {
        write(doc, '☐ Alpha');
        reconcile();
        final mine = index.entries.single;
        final theirs = mine.copyWith(doNow: const Stamped(true, 5));
        final serverAt = clock.millisecondsSinceEpoch + 10000;
        index.applyRemote(theirs, serverAt);
        final owed = index.owed.single;
        expect(owed.entry!.doNow.v, isTrue);
        expect(owed.updatedAt, greaterThan(serverAt));
      },
    );

    test(
      'a server delete older than a local change is outlived; a newer one wins',
      () {
        write(doc, '☐ Alpha');
        reconcile();
        final entry = index.entries.single;
        index.applyRemoteDelete(entry.id, 1);
        expect(index.byId(entry.id), isNotNull);
        index.applyRemoteDelete(entry.id, clock.millisecondsSinceEpoch + 1000);
        expect(index.byId(entry.id), isNull);
        expect(index.owed, isEmpty);
      },
    );

    test('survives a reload, owed records and cursor included', () {
      write(doc, '☐ Alpha\n☐ Bravo');
      reconcile();
      index.recordCursor(7);
      index.markScanned();
      final again = TaskIndex(store, now: () => clock)..load();
      expect(again.entries.toSet(), index.entries.toSet());
      expect(
        again.owed.map((o) => o.id).toSet(),
        index.owed.map((o) => o.id).toSet(),
      );
      expect(again.cursor, 7);
      expect(again.scanned, isTrue);
    });
  });

  group('ids minted on this device', () {
    String localId(String anchor) => '${localTaskIdPrefix}x$anchor';

    test('a task under one goes without a stone', () {
      write(doc, '☐ Alpha\n☐ Bravo');
      index.reconcileNote(noteId, doc, idFor: localId);
      write(doc, '☐ Alpha');
      index.reconcileNote(noteId, doc, idFor: localId);

      expect(index.entries.single.id, startsWith(localTaskIdPrefix));
      expect(index.owed.map((o) => o.id), [index.entries.single.id]);
    });

    test('rekeying moves each task onto the account id, state and all, and '
        'owes nothing for the id it leaves', () {
      write(doc, '☐ Alpha\n☐ Bravo');
      index.reconcileNote(noteId, doc, idFor: localId);
      final alpha = entryWhoseLineReads('Alpha');
      clock = clock.add(const Duration(minutes: 1));
      index.update(
        alpha.copyWith(dot: Stamped(true, clock.millisecondsSinceEpoch)),
      );

      index.rekey((noteId, anchor) => idFor(anchor));

      expect(
        {for (final e in index.entries) e.id},
        {for (final e in index.entries) idFor(e.anchor)},
      );
      final moved = index.byId(idFor(alpha.anchor))!;
      expect(moved.dot.v, isTrue);
      expect(moved.addedAt, alpha.addedAt);
      expect(index.owed.map((o) => o.id).toSet(), {
        for (final e in index.entries) e.id,
      });
      expect(index.owed.every((o) => o.entry != null), isTrue);
    });
  });

  group('repeating', () {
    const t1 = 1764500000000;
    const t2 = 1764500060000;
    final nine = TaskTime(DateTime(2026, 11, 17), 9 * 60, alert: true);
    final daily = TaskRepeat.daily(DateTime(2026, 11, 17));

    TaskEntry base() => TaskEntry(
      id: 'id',
      noteId: noteId,
      anchor: 'aaaaaaaaaaaa:3',
      words: const Stamped('0000000000000000', 100),
      addedAt: 100,
      time: Stamped(nine, t1),
    );

    TaskEntry repeating() => base().copyWith(repeat: Stamped(daily, t1));

    TaskEntry onLine(String words) {
      write(doc, '☐ $words');
      reconcile();
      final entry = index.entries.single;
      index.update(
        entry.copyWith(time: Stamped(nine, t1), repeat: Stamped(daily, t1)),
      );
      return index.entries.single;
    }

    void tickInNote(String words) {
      clock = clock.add(const Duration(minutes: 1));
      write(doc, '☑ $words');
      reconcile();
    }

    test('the rule and the ticks are left out until a task has them, and '
        'round-trip with the rule\'s stamp first', () {
      expect(base().toPayload().keys, isNot(contains('repeat')));
      expect(base().toPayload().keys, isNot(contains('ticks')));
      final ticked = repeating().copyWith(ticks: {'2026-11-16': t2});
      final payload = jsonDecode(jsonEncode(ticked.toPayload()));
      expect(jsonEncode(payload['repeat']), startsWith('{"at":$t1,"v":{'));
      final read = TaskEntry.fromPayload('id', payload)!;
      expect(read, ticked);
      expect(read.repeat.v, daily);
      expect(read.ticks, {'2026-11-16': t2});
      expect(read.extra, isEmpty);

      final stopped = ticked.copyWith(repeat: const Stamped(null, t2));
      final back = TaskEntry.fromPayload('id', stopped.toPayload())!;
      expect(back.repeat, const Stamped<TaskRepeat?>(null, t2));
      expect(back.repeating, isNull);
    });

    test('an older build keeps both as fields it can\'t read, writes them '
        'back as they came, and keeps the later rule', () {
      final newer = repeating().copyWith(ticks: {'2026-11-16': t2});
      final payload = jsonDecode(jsonEncode(newer.toPayload())) as Map;
      // A build from before repeats keeps what it can't read in extra.
      final older = base().copyWith(time: Stamped(nine, t2 + 1));
      final heldByOlder = TaskEntry(
        id: older.id,
        noteId: older.noteId,
        anchor: older.anchor,
        words: older.words,
        addedAt: older.addedAt,
        time: older.time,
        extra: {'repeat': payload['repeat'], 'ticks': payload['ticks']},
      );
      final read = TaskEntry.fromPayload(
        'id',
        jsonDecode(jsonEncode(heldByOlder.toPayload())),
      )!;
      expect(read.repeat.v, daily);
      expect(read.ticks, {'2026-11-16': t2});
      expect(read.time.v, nine);
      expect(read.extra, isEmpty);

      Map<String, Object?> kept(Stamped<TaskRepeat?> r) => {
        'repeat': jsonDecode(
          jsonEncode(r.toJsonStampFirst((v) => v?.toJson())),
        ),
      };
      final weekly = Stamped<TaskRepeat?>(
        TaskRepeat.weekly(DateTime(2026, 11, 17)),
        t2,
      );
      expect(mergeExtra(kept(Stamped(daily, t1)), kept(weekly)), kept(weekly));
      expect(mergeExtra(kept(weekly), kept(Stamped(daily, t1))), kept(weekly));
    });

    test(
      'a later build\'s kind of repeat is none here and stays as it came',
      () {
        final odd = {
          'at': t1,
          'v': {
            'every': 'hour',
            'interval': 1,
            'start': '2026-11-17',
            'weekStart': 1,
          },
        };
        final read = TaskEntry.fromPayload('id', {
          ...base().toPayload(),
          'repeat': odd,
          'ticks': {'2026-11-17': 0},
        })!;
        expect(read.repeating, isNull);
        expect(read.ticks, isEmpty);
        expect(read.toPayload()['repeat'], odd);
        expect(read.toPayload()['ticks'], {'2026-11-17': 0});
      },
    );

    test('ticks made offline on two devices meet, and the task moves past '
        'both, whichever side merges', () {
      final phone = repeating().copyWith(
        ticks: {'2026-11-17': t1 + 5},
        time: Stamped(
          TaskTime(DateTime(2026, 11, 18), nine.minute, alert: true),
          t1 + 5,
        ),
      );
      final mac = repeating().copyWith(
        ticks: {'2026-11-17': t1 + 7, '2026-11-18': t1 + 8},
        time: Stamped(
          TaskTime(DateTime(2026, 11, 19), nine.minute, alert: true),
          t1 + 3,
        ),
      );
      final a = phone.merge(mac);
      expect(a, mac.merge(phone));
      expect(a.time.v!.day, DateTime(2026, 11, 19));
      expect(a.ticks.keys, ['2026-11-17', '2026-11-18']);
    });

    test('a merge keeps a date skipped past the last tick, whichever side '
        'merges', () {
      final skipped = repeating().copyWith(
        ticks: {'2026-11-17': t1},
        time: Stamped(
          TaskTime(DateTime(2026, 11, 20), nine.minute, alert: true),
          t2,
        ),
      );
      expect(skipped.merge(repeating()).time.v!.day, DateTime(2026, 11, 20));
      expect(repeating().merge(skipped).time.v!.day, DateTime(2026, 11, 20));
    });

    test('a tick in the note counts once, moves the task on, and empties the '
        'box', () {
      final entry = onLine('Water the plants');
      tickInNote('Water the plants');
      final ticked = index.byId(entry.id)!;
      expect(ticked.time.v!.day, DateTime(2026, 11, 18));
      expect(ticked.ticks.keys, ['2026-11-17']);
      expect(index.takeRepeatResets((_) => true), {entry.id});

      // Read again before the box is emptied: no second tick, and the box
      // is still asked for.
      reconcile();
      expect(index.byId(entry.id), ticked);
      expect(index.takeRepeatResets((_) => true), {entry.id});

      write(doc, '☐ Water the plants');
      reconcile();
      final emptied = index.byId(entry.id)!;
      expect(emptied.doneAt.v, isNull);
      expect(emptied.ticks, ticked.ticks);
      expect(emptied.time.v!.day, DateTime(2026, 11, 18));
    });

    test('an older build\'s tick moves on here, and its box is emptied only '
        'once the server applies this device\'s record', () {
      final entry = onLine('Water the plants');
      final olderAt = clock.millisecondsSinceEpoch + 30000;
      index.applyRemote(
        entry.copyWith(doneAt: Stamped(olderAt, olderAt)),
        olderAt,
      );
      tickInNote('Water the plants');
      final healed = index.byId(entry.id)!;
      expect(healed.ticks, {'2026-11-17': olderAt});
      expect(healed.time.v!.day, DateTime(2026, 11, 18));
      expect(index.takeRepeatResets((_) => true), isEmpty);
      // Read again before the ack: still waiting.
      reconcile();
      expect(index.takeRepeatResets((_) => true), isEmpty);

      final sent = index.owed.single;
      index.acknowledge(sent.id, sent.updatedAt);
      expect(index.takeRepeatResets((_) => true), {entry.id});
    });

    test('when another device\'s heal reaches the server first, this one '
        'leaves the box to it', () {
      final entry = onLine('Water the plants');
      final olderAt = clock.millisecondsSinceEpoch + 30000;
      index.applyRemote(
        entry.copyWith(doneAt: Stamped(olderAt, olderAt)),
        olderAt,
      );
      tickInNote('Water the plants');
      final theirs = index.byId(entry.id)!;
      index.applyRemote(theirs, olderAt + 60000);
      final sent = index.owed.single;
      index.acknowledge(sent.id, sent.updatedAt);
      expect(index.takeRepeatResets((_) => true), isEmpty);
      reconcile();
      expect(index.takeRepeatResets((_) => true), isEmpty);
      expect(index.byId(entry.id)!.ticks, {'2026-11-17': olderAt});
    });

    test('a device with its own unsent change to a task another device '
        'ticked leaves the box to that device, as two emptyings of one box '
        'leave two boxes', () {
      final entry = onLine('Water the plants');
      index.update(index.byId(entry.id)!.copyWith(dot: Stamped(true, t1 + 1)));
      final theirAt = clock.millisecondsSinceEpoch + 20000;
      index.applyRemote(
        index
            .byId(entry.id)!
            .copyWith(
              dot: const Stamped(false, 0),
              doneAt: Stamped(theirAt, theirAt),
              ticks: {'2026-11-17': theirAt},
              time: Stamped(
                TaskTime(DateTime(2026, 11, 18), nine.minute, alert: true),
                theirAt,
              ),
            ),
        theirAt + 1,
      );
      tickInNote('Water the plants');
      expect(index.byId(entry.id)!.ticks, {'2026-11-17': theirAt});
      expect(index.takeRepeatResets((_) => true), isEmpty);
    });

    test('the device that ticked still empties the box after a restart, '
        'until it sees the box empty', () {
      final entry = onLine('Water the plants');
      tickInNote('Water the plants');
      expect(index.takeRepeatResets((_) => false), isEmpty);

      index = TaskIndex(store, now: () => clock)..load();
      reconcile();
      expect(index.takeRepeatResets((_) => true), {entry.id});

      write(doc, '☐ Water the plants');
      reconcile();
      index = TaskIndex(store, now: () => clock)..load();
      write(doc, '☑ Water the plants');
      reconcile();
      expect(index.byId(entry.id)!.ticks.length, 2);
    });

    test('a tick taken before signing in still empties its box under the '
        'account id', () {
      String local(String anchor) => '${localTaskIdPrefix}x$anchor';
      write(doc, '☐ Water the plants');
      index.reconcileNote(noteId, doc, idFor: local);
      final entry = index.entries.single;
      index.update(
        entry.copyWith(time: Stamped(nine, t1), repeat: Stamped(daily, t1)),
      );
      clock = clock.add(const Duration(minutes: 1));
      write(doc, '☑ Water the plants');
      index.reconcileNote(noteId, doc, idFor: local);
      expect(index.takeRepeatResets((_) => false), isEmpty);

      index.rekey((noteId, anchor) => idFor(anchor));
      index = TaskIndex(store, now: () => clock)..load();
      reconcile();
      expect(index.takeRepeatResets((_) => true), {idFor(entry.anchor)});
    });

    test('the last date ticked in the note is done, and unticking it opens '
        'it again on that date', () {
      write(doc, '☐ Water the plants');
      reconcile();
      final entry = index.entries.single;
      index.update(
        entry.copyWith(
          time: Stamped(nine, t1),
          repeat: Stamped(
            TaskRepeat(
              every: RepeatEvery.day,
              start: DateTime(2026, 11, 15),
              endsOn: DateTime(2026, 11, 17),
            ),
            t1,
          ),
        ),
      );
      tickInNote('Water the plants');
      final done = index.byId(entry.id)!;
      expect(done.doneAt.v, isNotNull);
      expect(done.time.v, nine);
      expect(done.ticks.values.single, done.doneAt.v);
      expect(index.takeRepeatResets((_) => true), isEmpty);

      clock = clock.add(const Duration(minutes: 1));
      write(doc, '☐ Water the plants');
      reconcile();
      final open = index.byId(entry.id)!;
      expect(open.doneAt.v, isNull);
      expect(open.ticks.values.single, isNegative);
      expect(open.time.v, nine);
    });
  });
}
