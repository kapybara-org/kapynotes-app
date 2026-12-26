import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/ticktick.dart';
import 'package:kapy_notes/import/task_lists.dart';

const _fixture = ImportInput(
  'test/fixtures/import/ticktick/TickTick-backup-2026-12-01.csv',
);

const _columns = [
  'Folder Name',
  'List Name',
  'Title',
  'Kind',
  'Tags',
  'Content',
  'Is Check list',
  'Start Date',
  'Due Date',
  'Reminder',
  'Repeat',
  'Priority',
  'Status',
  'Created Time',
  'Completed Time',
  'Order',
  'Timezone',
  'Is All Day',
  'Is Floating',
  'Column Name',
  'Column Order',
  'View Mode',
  'taskId',
  'parentId',
];

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('kapy-import-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// A backup CSV as TickTick writes one: three header records, then every
/// column of every row quoted.
ImportInput _backup(List<Map<String, String>> rows, {String name = 'b.csv'}) {
  String cell(String v) => '"${v.replaceAll('"', '""')}"';
  final text = StringBuffer(
    '"Date: 2026-12-01+0000"\n"Version: 7.1"\n"Status: \n0 Normal\n1 Completed\n2 Archived"\n',
  )..writeln(_columns.map(cell).join(','));
  for (final row in rows) {
    text.writeln(_columns.map((c) => cell(row[c] ?? '')).join(','));
  }
  final file = File('${_temp().path}/$name')
    ..writeAsStringSync(text.toString());
  return ImportInput(file.path);
}

Map<String, String> _task(
  String id,
  String title, {
  String list = 'L',
  String folder = '',
  String parent = '',
  Map<String, String> more = const {},
}) => {
  'Folder Name': folder,
  'List Name': list,
  'Title': title,
  'Kind': 'TEXT',
  'Status': '0',
  'Is All Day': 'false',
  'taskId': id,
  'parentId': parent,
  ...more,
};

void main() {
  final now = DateTime(2026, 12, 2, 10);
  final source = TickTickSource(now: () => now);

  ImportedNote byKey(ImportRead read, String key) =>
      read.notes.singleWhere((n) => n.key == key);

  final cleaning = DateTime.parse('2026-12-05T00:00:00+0000').toLocal();
  final cleaningDay = DateTime(cleaning.year, cleaning.month, cleaning.day);
  final packing = DateTime.parse('2026-12-20T03:30:00+0000').toLocal();
  final packingDay = DateTime(packing.year, packing.month, packing.day);

  group('backup', () {
    test(
      'makes notes for notes, then lists, keyed by id and by list',
      () async {
        final read = await source.read([_fixture]);
        expect(read.app, ImportApp.ticktick);
        expect(read.inputNames, ['TickTick-backup-2026-12-01.csv']);
        expect(read.skipped, isEmpty);
        expect(read.notes.map((n) => n.key).toList(), [
          'ticktick:5',
          'ticktick:list:Personal/Errands',
          'ticktick:list:Inbox',
        ]);
      },
    );

    test(
      'keeps a NOTE as a note of its own, its content read as markdown',
      () async {
        final note = byKey(await source.read([_fixture]), 'ticktick:5');
        expect(
          note.content.text,
          'Garden layout\nBeds along the south wall\nCompost by the gate',
        );
        final bold = note.content.formats.single;
        expect(bold.format, NoteFormat.bold);
        expect(note.content.text.substring(bold.start, bold.end), 'south');
        expect(note.folder, ['Ideas']);
        expect(note.tags, isEmpty);
        expect(note.tasks, 0);
        expect(note.times, isEmpty);
        expect(note.createdAt, DateTime.parse('2026-09-01T09:00:00+0000'));
        expect(note.updatedAt, note.createdAt);
      },
    );

    test(
      'files a list under its folder and list names, one note of its tasks',
      () async {
        final read = await source.read([_fixture]);
        final errands = byKey(read, 'ticktick:list:Personal/Errands');
        expect(errands.folder, ['Personal', 'Errands']);
        expect(
          errands.content.text,
          'Errands\n☐ Pick up dry cleaning\n  ☐ Bring receipt'
          '\n☐ Packing list\n  ☑ Charger\n  ☐ Toothbrush\n  ☐ Book',
        );
        expect(errands.tasks, 6);
        expect(errands.tags, ['town', 'travel']);
        expect(errands.createdAt, DateTime.parse('2026-11-20T10:00:00+0000'));
        expect(errands.updatedAt, DateTime.parse('2026-11-21T09:00:00+0000'));
      },
    );

    test(
      'gives each dated task its own time: an all-day one 9:00 with no '
      'reminder, a timed one its minute, reminding only when TickTick did',
      () async {
        final read = await source.read([_fixture]);
        final errands = byKey(read, 'ticktick:list:Personal/Errands');
        expect(errands.times.map((t) => t.words), [
          'Pick up dry cleaning',
          'Packing list',
        ]);
        final [cleaningTime, packingTime] = errands.times;
        expect(
          cleaningTime.time,
          TaskTime(cleaningDay, importedTaskMinute, alert: false),
        );
        expect(cleaningTime.dayOnly, isTrue);
        expect(
          packingTime.time,
          TaskTime(
            packingDay,
            packing.hour * 60 + packing.minute,
            alert: false,
          ),
        );
        expect(packingTime.dayOnly, isFalse);
        expect(errands.times.every((t) => t.repeat == null), isTrue);
      },
    );

    test(
      'treats Status 2 as done and puts an undated list in a note of its name',
      () async {
        final note = byKey(
          await source.read([_fixture]),
          'ticktick:list:Inbox',
        );
        expect(note.content.text, 'Inbox\n☑ Renew gym');
        expect(note.folder, ['Inbox']);
        expect(note.tasks, 1);
        expect(note.times, isEmpty);
        expect(note.createdAt, DateTime.parse('2026-10-01T09:00:00+0000'));
        expect(note.updatedAt, DateTime.parse('2026-10-02T09:00:00+0000'));
      },
    );

    test('drops priorities, orders and columns it does not use', () async {
      final read = await source.read([_fixture]);
      for (final note in read.notes) {
        expect(note.content.text, isNot(contains('1099511627776')));
        expect(note.content.text, isNot(contains('Priority')));
      }
    });
  });

  group('tasks', () {
    test(
      'places a child right after its parent, even when it comes first',
      () async {
        final read = await source.read([
          _backup([
            _task('c', 'Child', parent: 'p'),
            _task('p', 'Parent'),
            _task('g', 'Grandchild', parent: 'c'),
            _task('c2', 'Second child', parent: 'p'),
            _task('o', 'Other'),
          ]),
        ]);
        expect(
          read.notes.single.content.text,
          'L\n☐ Parent\n  ☐ Child\n    ☐ Grandchild\n  ☐ Second child\n☐ Other',
        );
      },
    );

    test(
      'treats a task whose parent is missing or in another list as a task of its own',
      () async {
        final read = await source.read([
          _backup([
            _task('a', 'A', list: 'One'),
            _task('b', 'B', list: 'Two', parent: 'a'),
            _task('c', 'C', list: 'Two', parent: 'nope'),
          ]),
        ]);
        expect(read.notes.map((n) => n.content.text).toList(), [
          'One\n☐ A',
          'Two\n☐ B\n☐ C',
        ]);
      },
    );

    test('keeps every task of a parent cycle', () async {
      final read = await source.read([
        _backup([_task('a', 'A', parent: 'b'), _task('b', 'B', parent: 'a')]),
      ]);
      expect(read.notes.single.content.text, 'L\n☐ A\n  ☐ B');
    });

    test(
      'puts other lines of a checklist\'s content under it as details',
      () async {
        final read = await source.read([
          _backup([
            _task(
              '1',
              'Pack',
              more: {
                'Kind': 'CHECKLIST',
                'Content': 'Remember the keys\n▪Charger\r\n  ▫ Book  \n▫\n',
              },
            ),
            _task(
              '2',
              'Text',
              more: {'Content': '▪ not a subtask\nsecond line'},
            ),
          ]),
        ]);
        expect(
          read.notes.single.content.text,
          'L\n☐ Pack\n  Remember the keys\n  ☑ Charger\n  ☐ Book\n☐ Text\n  ▪ not a subtask\n  second line',
        );
      },
    );

    test('reads Status 0 as open and 1 and 2 as done', () async {
      final read = await source.read([
        _backup([
          _task('1', 'Open'),
          _task('2', 'Done', more: {'Status': '1'}),
          _task('3', 'Archived', more: {'Status': '2'}),
        ]),
      ]);
      expect(read.notes.single.content.text, 'L\n☐ Open\n☑ Done\n☑ Archived');
    });

    test(
      'keeps the date for an all-day task and the minute for a timed one',
      () async {
        final read = await source.read([
          _backup([
            _task(
              '1',
              'All day',
              more: {
                'Due Date': '2026-12-09T18:30:00+0000',
                'Is All Day': 'true',
              },
            ),
            _task(
              '2',
              'Timed',
              more: {
                'Due Date': '2026-12-09T18:30:00+0000',
                'Is All Day': 'false',
              },
            ),
            _task(
              '3',
              'Offset',
              more: {
                'Due Date': '2026-12-11T09:00:00+05:30',
                'Is All Day': 'false',
              },
            ),
          ]),
        ]);
        final allDay = DateTime.parse('2026-12-09T18:30:00+0000').toLocal();
        final timed = allDay;
        final offset = DateTime.parse('2026-12-11T09:00:00+05:30').toLocal();
        DateTime day(DateTime at) => DateTime(at.year, at.month, at.day);
        final note = read.notes.single;
        expect(note.content.text, 'L\n☐ All day\n☐ Timed\n☐ Offset');
        expect(note.times.map((t) => (t.words, t.time)), [
          ('All day', TaskTime(day(allDay), importedTaskMinute, alert: false)),
          (
            'Timed',
            TaskTime(day(timed), timed.hour * 60 + timed.minute, alert: false),
          ),
          (
            'Offset',
            TaskTime(
              day(offset),
              offset.hour * 60 + offset.minute,
              alert: false,
            ),
          ),
        ]);
      },
    );

    test('turns a repeat it can follow into a repeat, and reminds when '
        'TickTick did', () async {
      final read = await source.read([
        _backup([
          _task(
            '1',
            'Water',
            more: {
              'Due Date': '2026-12-08T04:00:00+0000',
              'Repeat': 'RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,FR',
              'Reminder': 'TRIGGER:PT0S',
            },
          ),
          _task(
            '2',
            'Hourly',
            more: {
              'Due Date': '2026-12-08T04:00:00+0000',
              'Repeat': 'RRULE:FREQ=HOURLY;INTERVAL=1',
            },
          ),
        ]),
      ]);
      final due = DateTime.parse('2026-12-08T04:00:00+0000').toLocal();
      final day = DateTime(due.year, due.month, due.day);
      final note = read.notes.single;
      expect(
        note.content.text,
        'L\n☐ Water\n☐ Hourly · RRULE:FREQ=HOURLY;INTERVAL=1',
      );
      final [water, hourly] = note.times;
      expect(
        water.time,
        TaskTime(day, due.hour * 60 + due.minute, alert: true),
      );
      expect(
        water.repeat,
        TaskRepeat(
          every: RepeatEvery.week,
          interval: 2,
          days: const [2, 5],
          start: day,
        ),
      );
      expect(hourly.repeat, isNull);
      expect(hourly.time.alert, isFalse);
      expect(note.repeatsInWords, 1);
    });

    test('keeps the repeat words after a task with no date', () async {
      final read = await source.read([
        _backup([
          _task('1', 'Water', more: {'Repeat': 'FREQ=WEEKLY;INTERVAL=1'}),
        ]),
      ]);
      expect(
        read.notes.single.content.text,
        'L\n☐ Water · FREQ=WEEKLY;INTERVAL=1',
      );
    });

    test('ignores a due date it cannot read', () async {
      final read = await source.read([
        _backup([
          _task('1', 'Odd', more: {'Due Date': 'soon'}),
        ]),
      ]);
      expect(read.notes.single.times, isEmpty);
      expect(read.notes.single.content.text, 'L\n☐ Odd');
    });

    test(
      'names lists by folder and list, so one name in two folders stays apart',
      () async {
        final read = await source.read([
          _backup([
            _task('1', 'A', folder: 'Home', list: 'Chores'),
            _task('2', 'B', folder: 'Work', list: 'Chores'),
            _task('3', 'C', list: 'Chores'),
            _task('4', 'D', list: ''),
          ]),
        ]);
        expect(read.notes.map((n) => n.key).toList(), [
          'ticktick:list:Home/Chores',
          'ticktick:list:Work/Chores',
          'ticktick:list:Chores',
          'ticktick:list:Inbox',
        ]);
        expect(read.notes.map((n) => n.folder.join('>')).toList(), [
          'Home>Chores',
          'Work>Chores',
          'Chores',
          'Inbox',
        ]);
      },
    );

    test('gives tags once each to the list note', () async {
      final read = await source.read([
        _backup([
          _task('1', 'A', more: {'Tags': 'one, Two'}),
          _task('2', 'B', more: {'Tags': 'two,three,'}),
        ]),
      ]);
      expect(read.notes.single.tags, ['one', 'Two', 'three']);
    });

    test('skips rows with no title and says so', () async {
      final read = await source.read([
        _backup([
          _task('1', ''),
          _task('2', '', more: {'Kind': 'NOTE'}),
          _task('3', 'Kept'),
        ]),
      ]);
      expect(read.notes.single.content.text, 'L\n☐ Kept');
      expect(read.skipped.map((s) => s.reason).toList(), [
        ImportSkipReason.empty,
        ImportSkipReason.empty,
      ]);
    });

    test('reads a task once when two backups hold it', () async {
      final rows = [_task('1', 'Same'), _task('2', 'Other')];
      final read = await source.read([
        _backup(rows),
        _backup(rows, name: 'c.csv'),
      ]);
      expect(read.notes.single.content.text, 'L\n☐ Same\n☐ Other');
    });
  });

  group('notes', () {
    test('writes markdown lists, tasks and a title-only note', () async {
      final read = await source.read([
        _backup([
          _task(
            'n1',
            'Plan',
            more: {
              'Kind': 'NOTE',
              'Tags': 'x,y',
              'Content': '- one\n- two\n\n- [ ] todo\n- [x] done',
            },
          ),
          _task('n2', 'Just a title', more: {'Kind': 'NOTE'}),
          _task(
            '',
            'No id',
            folder: 'F',
            list: 'G',
            more: {'Kind': 'NOTE', 'Content': 'body'},
          ),
        ]),
      ]);
      expect(read.notes[0].content.text, 'Plan\n• one\n• two\n☐ todo\n☑ done');
      expect(read.notes[0].tags, ['x', 'y']);
      expect(read.notes[1].content.text, 'Just a title');
      expect(read.notes[2].key, 'ticktick:F/G/No id');
      expect(read.notes[2].folder, ['F', 'G']);
      expect(read.notes[2].content.text, 'No id\nbody');
    });
  });

  group('wrong files', () {
    test('throws when no input is a TickTick backup', () async {
      for (final input in [
        const ImportInput('test/fixtures/import/todoist/Home.csv'),
        ImportInput(
          (File(
            '${_temp().path}/x.csv',
          )..writeAsStringSync('Title,Kind\nA,TEXT')).path,
        ),
        const ImportInput('test/fixtures/import/keep/takeout-keep.zip'),
      ]) {
        await expectLater(
          source.read([input]),
          throwsA(
            isA<ImportNotThisApp>().having(
              (e) => e.app,
              'app',
              ImportApp.ticktick,
            ),
          ),
          reason: input.name,
        );
      }
    });

    test('reads the backup and reports a file it cannot read', () async {
      final read = await source.read([
        const ImportInput('test/fixtures/import/todoist/Home.csv'),
        _fixture,
      ]);
      expect(read.notes, isNotEmpty);
      expect(read.skipped.single.reason, ImportSkipReason.unreadable);
      expect(read.skipped.single.name, 'Home.csv');
    });
  });

  group('claims', () {
    test('a backup CSV', () => expect(source.claims(_fixture), isTrue));

    test('nothing else', () {
      for (final path in [
        'test/fixtures/import/todoist/Home.csv',
        'test/fixtures/import/keep/takeout-keep.zip',
        'test/fixtures/import/ticktick',
        'test/fixtures/import/ticktick/missing.csv',
      ]) {
        expect(source.claims(ImportInput(path)), isFalse, reason: path);
      }
    });
  });
}
