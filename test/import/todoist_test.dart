import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/todoist.dart';
import 'package:kapy_notes/import/task_lists.dart';

const _zip = ImportInput(
  'test/fixtures/import/todoist/Todoist backup 2026-12-01.zip',
);
const _csv = ImportInput('test/fixtures/import/todoist/Home.csv');
const _header =
    'TYPE,CONTENT,DESCRIPTION,PRIORITY,INDENT,AUTHOR,RESPONSIBLE,DATE,DATE_LANG,TIMEZONE,DURATION,DURATION_UNIT,DEADLINE,DEADLINE_LANG';

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('kapy-import-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// A project CSV in the order Todoist writes it, from rows given as maps.
ImportInput _project(String name, List<Map<String, String>> rows) {
  const columns = [
    'TYPE',
    'CONTENT',
    'DESCRIPTION',
    'PRIORITY',
    'INDENT',
    'AUTHOR',
    'RESPONSIBLE',
    'DATE',
    'DATE_LANG',
    'TIMEZONE',
    'DURATION',
    'DURATION_UNIT',
    'DEADLINE',
    'DEADLINE_LANG',
  ];
  String cell(String v) => '"${v.replaceAll('"', '""')}"';
  final text = StringBuffer('\uFEFF$_header\r\n');
  for (final row in rows) {
    text.write('${columns.map((c) => cell(row[c] ?? '')).join(',')}\r\n');
  }
  final file = File('${_temp().path}/$name')
    ..writeAsStringSync(text.toString());
  return ImportInput(file.path);
}

Map<String, String> _task(
  String content, [
  Map<String, String> more = const {},
]) => {'TYPE': 'task', 'CONTENT': content, 'INDENT': '1', ...more};

void main() {
  final now = DateTime(2026, 12, 2, 10);
  final source = TodoistSource(now: () => now);

  ImportedNote byKey(ImportRead read, String key) =>
      read.notes.singleWhere((n) => n.key == key);

  Future<List<ImportedNote>> notesOf(
    List<Map<String, String>> rows, {
    DateTime? at,
  }) async => (await TodoistSource(
    now: () => at ?? now,
  ).read([_project('P.csv', rows)])).notes;

  group('backup zip', () {
    test('makes a note per project with tasks, keyed by project id', () async {
      final read = await source.read([_zip]);
      expect(read.app, ImportApp.todoist);
      expect(read.notes.map((n) => n.key).toList(), [
        'todoist:2203306141',
        'todoist:2203306142',
      ]);
      expect(read.inputNames, ['Todoist backup 2026-12-01.zip']);
    });

    test(
      'keeps every task, section, comment and deadline in the project note',
      () async {
        final note = byKey(await source.read([_zip]), 'todoist:2203306141');
        expect(
          note.content.text,
          'Home\n☐ Pay electricity bill\n'
          '  Account no. is on the last bill [[file https://files.todoist.com/abc/bill.pdf]]\n'
          '☐ Water plants\nRepairs\n☐ Fix the tap\n  Kitchen, left side\n'
          '  ☐ Buy washer\n☐ Paint the gate · deadline 31 Jan 2027',
        );
        expect(note.folder, ['Home']);
        expect(note.tasks, 5);
        final section = note.content.formats.single;
        expect(section.format, NoteFormat.subtitle);
        expect(
          note.content.text.substring(section.start, section.end),
          'Repairs',
        );
      },
    );

    test('gives each dated task its own time, and a repeat it can follow a '
        'repeat from its next date', () async {
      final read = await source.read([_zip]);
      final home = byKey(read, 'todoist:2203306141');
      expect(home.times.map((t) => (t.words, t.time, t.repeat)), [
        (
          'Pay electricity bill',
          TaskTime(DateTime(2026, 12, 10), importedTaskMinute, alert: false),
          null,
        ),
        (
          'Water plants',
          TaskTime(DateTime(2026, 12, 5), importedTaskMinute, alert: false),
          TaskRepeat(
            every: RepeatEvery.week,
            days: const [DateTime.saturday],
            start: DateTime(2026, 12, 5),
          ),
        ),
        (
          'Fix the tap',
          TaskTime(DateTime(2026, 12, 6), 18 * 60 + 30, alert: true),
          null,
        ),
      ]);
      expect(home.repeatsInWords, 0);
    });

    test(
      'moves labels out of the words into tags on every note of the project',
      () async {
        final read = await source.read([_zip]);
        for (final note in read.notes.where(
          (n) => n.key.startsWith('todoist:2203306141'),
        )) {
          expect(note.tags, ['bills']);
          expect(note.content.text, isNot(contains('@bills')));
        }
        expect(byKey(read, 'todoist:2203306142').tags, isEmpty);
      },
    );

    test('reads a date without a year as the next one from now', () async {
      final note = byKey(await source.read([_zip]), 'todoist:2203306142');
      expect(note.content.text, 'Work\n☐ Send the Q4 report');
      expect(note.times.single.time.day, DateTime(2026, 12, 12));
      final later = await TodoistSource(
        now: () => DateTime(2026, 12, 20),
      ).read([_zip]);
      expect(later.notes.last.times.single.time.day, DateTime(2027, 12, 12));
    });

    test('drops priorities and skips a project with no tasks', () async {
      final read = await source.read([_zip]);
      expect(
        read.notes.map((n) => n.content.text).join('\n'),
        isNot(contains(RegExp('priority|p1|p2', caseSensitive: false))),
      );
      expect(read.skipped.map((s) => (s.reason, s.name)).toList(), [
        (ImportSkipReason.empty, 'Inbox'),
      ]);
    });

    test('dates the notes at the time of the import', () async {
      final read = await source.read([_zip]);
      expect(
        read.notes.every((n) => n.createdAt == now && n.updatedAt == now),
        isTrue,
      );
    });
  });

  group('project CSV', () {
    test('keys a project by name when its file has no id', () async {
      final read = await source.read([_csv]);
      expect(read.notes.map((n) => n.key).toList(), ['todoist:Home']);
      expect(read.notes.first.folder, ['Home']);
      expect(
        read.notes.first.content.text,
        startsWith('Home\n☐ Pay electricity bill'),
      );
    });

    test('reads several CSVs at once', () async {
      final a = _project('Errands.csv', [_task('Milk')]);
      final b = _project('Work [55].csv', [_task('Report')]);
      final read = await source.read([a, b]);
      expect(read.notes.map((n) => '${n.key} ${n.folder}').toList(), [
        'todoist:Errands [Errands]',
        'todoist:55 [Work]',
      ]);
    });
  });

  group('dates', () {
    Future<(DateTime?, String)> due(String date, {DateTime? at}) async {
      final notes = await notesOf([
        _task('Go', {'DATE': date}),
      ], at: at);
      return (
        notes.single.times.firstOrNull?.time.day,
        notes.single.content.text,
      );
    }

    Future<ImportedTaskTime?> timeOf(String date, {DateTime? at}) async =>
        (await notesOf([
          _task('Go', {'DATE': date}),
        ], at: at)).single.times.firstOrNull;

    test('reads ISO dates with and without a time', () async {
      expect((await due('2026-12-10')).$1, DateTime(2026, 12, 10));
      final timed = await due('2026-12-10 18:30');
      expect(timed.$1, DateTime(2026, 12, 10));
      expect(timed.$2, 'P\n☐ Go');
      expect((await timeOf('2026-12-10 18:30'))!.time.minute, 18 * 60 + 30);
      expect((await timeOf('2026-12-10'))!.dayOnly, isTrue);
    });

    test(
      'reads English month and day in either order, with or without a year',
      () async {
        expect((await due('Dec 12')).$1, DateTime(2026, 12, 12));
        expect((await due('12 Dec')).$1, DateTime(2026, 12, 12));
        expect((await due('December 12th')).$1, DateTime(2026, 12, 12));
        expect((await due('Dec 12 2026')).$1, DateTime(2026, 12, 12));
        expect((await due('Dec 12, 2027')).$1, DateTime(2027, 12, 12));
        expect((await due('3 Jan 2027')).$1, DateTime(2027, 1, 3));
      },
    );

    test(
      'takes the next occurrence: today stays, yesterday goes to next year',
      () async {
        expect((await due('Dec 2')).$1, DateTime(2026, 12, 2));
        expect((await due('Dec 1')).$1, DateTime(2027, 12, 1));
        expect((await due('Feb 3')).$1, DateTime(2027, 2, 3));
      },
    );

    test('reads a time of day in English forms', () async {
      for (final (date, minute) in [
        ('Dec 12 6pm', 18 * 60),
        ('Dec 12 at 6:05 PM', 18 * 60 + 5),
        ('12 Dec 12am', 0),
        ('Dec 12 12pm', 12 * 60),
        ('Dec 12 07:30', 7 * 60 + 30),
      ]) {
        final time = await timeOf(date);
        expect(time!.words, 'Go', reason: date);
        expect(
          time.time,
          TaskTime(DateTime(2026, 12, 12), minute, alert: true),
          reason: date,
        );
      }
    });

    test('turns a repeat it can follow into a repeat from its next date, '
        'with its time', () async {
      for (final (date, first, minute, rule) in [
        (
          'every sat',
          DateTime(2026, 12, 5),
          null,
          TaskRepeat(
            every: RepeatEvery.week,
            days: const [6],
            start: DateTime(2026, 12, 5),
          ),
        ),
        (
          'every day at 7am',
          DateTime(2026, 12, 2),
          7 * 60,
          TaskRepeat(every: RepeatEvery.day, start: DateTime(2026, 12, 2)),
        ),
        (
          'every 15th',
          DateTime(2026, 12, 15),
          null,
          TaskRepeat(
            every: RepeatEvery.month,
            monthDay: 15,
            start: DateTime(2026, 12, 15),
          ),
        ),
        (
          'every last friday',
          DateTime(2026, 12, 25),
          null,
          TaskRepeat(
            every: RepeatEvery.month,
            nth: const MonthWeekday(-1, 5),
            start: DateTime(2026, 12, 25),
          ),
        ),
      ]) {
        final notes = await notesOf([
          _task('Go', {'DATE': date}),
        ]);
        final time = notes.single.times.single;
        expect(notes.single.content.text, 'P\n☐ Go', reason: date);
        expect(time.time.day, first, reason: date);
        expect(time.time.minute, minute ?? importedTaskMinute, reason: date);
        expect(time.repeat, rule, reason: date);
      }
    });

    test('keeps anything else as words and leaves the task undated', () async {
      for (final date in [
        'every! 3 days',
        'every 3 hours',
        'every 2 weeks starting Dec 12',
        'Dec 32',
        'Smarch 4',
        '2026-13-45',
      ]) {
        final notes = await notesOf([
          _task('Go', {'DATE': date}),
        ]);
        expect(notes.single.times, isEmpty, reason: date);
        expect(notes.single.repeatsInWords, 1, reason: date);
        expect(notes.single.content.text, 'P\n☐ Go · $date', reason: date);
      }
    });

    test(
      'keeps a deadline as words, with the year only when it is not this one',
      () async {
        final notes = await notesOf([
          _task('A', {'DEADLINE': '2026-12-31'}),
          _task('B', {'DEADLINE': 'Jan 5 2027'}),
          _task('C', {'DEADLINE': 'next friday'}),
          _task('D', {'DATE': 'every mon', 'DEADLINE': '2026-12-24'}),
        ]);
        expect(
          notes.single.content.text,
          'P\n☐ A · deadline 31 Dec\n☐ B · deadline 5 Jan 2027\n☐ C · deadline next friday\n☐ D · deadline 24 Dec',
        );
      },
    );
  });

  group('rows', () {
    test('maps indent 1 to 5 to depth 0 to 4', () async {
      final notes = await notesOf([
        for (var i = 1; i <= 5; i++) _task('L$i', {'INDENT': '$i'}),
        _task('Deep', {'INDENT': '9'}),
        _task('Odd', {'INDENT': 'x'}),
      ]);
      expect(
        notes.single.content.text,
        'P\n☐ L1\n  ☐ L2\n    ☐ L3\n      ☐ L4\n        ☐ L5\n        ☐ Deep\n☐ Odd',
      );
    });

    test('puts a description first, then comments, under their task', () async {
      final notes = await notesOf([
        _task('Fix', {'DESCRIPTION': 'left side'}),
        {'TYPE': 'note', 'CONTENT': 'first comment'},
        {'TYPE': 'note', 'CONTENT': 'second comment'},
        {'TYPE': 'note', 'CONTENT': ''},
        _task('Next'),
      ]);
      expect(
        notes.single.content.text,
        'P\n☐ Fix\n  left side\n  first comment\n  second comment\n☐ Next',
      );
    });

    test('puts a comment on the project itself under its name', () async {
      final notes = await notesOf([
        {'TYPE': 'note', 'CONTENT': 'About this project'},
        _task('Do'),
      ]);
      expect(notes.single.content.text, 'P\nAbout this project\n☐ Do');
    });

    test(
      'tags the project with each label once, ignoring case, and leaves emails',
      () async {
        final notes = await notesOf([
          _task('Buy milk @Home @errands'),
          _task('write to me@example.com @home'),
          _task('@solo'),
        ]);
        expect(notes.single.tags, ['Home', 'errands', 'solo']);
        expect(
          notes.single.content.text,
          'P\n☐ Buy milk\n☐ write to me@example.com',
        );
      },
    );

    test(
      'ignores meta rows, unknown types and sections with no name',
      () async {
        final notes = await notesOf([
          {'TYPE': 'meta', 'CONTENT': 'view_style=list'},
          {'TYPE': 'section', 'CONTENT': 'A'},
          _task('One'),
          {'TYPE': 'section', 'CONTENT': ''},
          _task('Two'),
          {'TYPE': 'other', 'CONTENT': 'x'},
        ]);
        expect(notes.single.content.text, 'P\nA\n☐ One\n☐ Two');
      },
    );

    test(
      'reads columns by name when the file orders them differently',
      () async {
        final dir = _temp();
        final file = File('${dir.path}/Odd.csv')
          ..writeAsStringSync(
            'DATE,CONTENT,INDENT,TYPE\n2026-12-10,Moved,1,task\n',
          );
        final read = await source.read([ImportInput(file.path)]);
        expect(read.notes.single.times.single.time.day, DateTime(2026, 12, 10));
        expect(read.notes.single.content.text, 'Odd\n☐ Moved');
      },
    );
  });

  group('wrong files', () {
    test('throws when no input is a Todoist export', () async {
      Future<void> expectNot(ImportInput input) => expectLater(
        source.read([input]),
        throwsA(
          isA<ImportNotThisApp>().having(
            (e) => e.app,
            'app',
            ImportApp.todoist,
          ),
        ),
      );
      await expectNot(
        const ImportInput('test/fixtures/import/keep/takeout-keep.zip'),
      );
      await expectNot(
        const ImportInput(
          'test/fixtures/import/ticktick/TickTick-backup-2026-12-01.csv',
        ),
      );
      await expectNot(
        ImportInput(
          (File('${_temp().path}/x.csv')..writeAsStringSync('a,b\n1,2')).path,
        ),
      );
    });

    test('reads the Todoist input and reports the one that is not', () async {
      final read = await source.read([
        const ImportInput(
          'test/fixtures/import/ticktick/TickTick-backup-2026-12-01.csv',
        ),
        _csv,
      ]);
      expect(read.notes, hasLength(1));
      expect(read.skipped.single.reason, ImportSkipReason.unreadable);
    });

    test('ignores other files inside a backup zip', () async {
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('notes.txt', [1]))
        ..addFile(ArchiveFile.bytes('__MACOSX/Home [1].csv', [1]))
        ..addFile(
          ArchiveFile.bytes(
            'backup/Home [1].csv',
            File(_csv.path).readAsBytesSync(),
          ),
        );
      final file = File('${_temp().path}/b.zip')
        ..writeAsBytesSync(ZipEncoder().encode(archive));
      final read = await source.read([ImportInput(file.path)]);
      expect(read.notes.first.key, 'todoist:1');
      expect(read.skipped, isEmpty);
    });
  });

  group('claims', () {
    test('a backup zip and a project CSV', () {
      expect(source.claims(_zip), isTrue);
      expect(source.claims(_csv), isTrue);
    });

    test('nothing else', () {
      for (final path in [
        'test/fixtures/import/keep/takeout-keep.zip',
        'test/fixtures/import/ticktick/TickTick-backup-2026-12-01.csv',
        'test/fixtures/import/markdown/Vault/plain.txt',
        'test/fixtures/import/todoist',
        'test/fixtures/import/missing.csv',
      ]) {
        expect(source.claims(ImportInput(path)), isFalse, reason: path);
      }
    });
  });
}
