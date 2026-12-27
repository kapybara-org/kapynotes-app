import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/core/oauth/oauth_random.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_session.dart';
import 'package:kapy_notes/import/import_times.dart';
import 'package:kapy_notes/import/repeats.dart';
import 'package:kapy_notes/import/sources/microsoft_todo.dart';
import 'package:kapy_notes/import/todo_graph.dart';
import 'package:kapy_notes/sync/doc_store.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'microsoft-todo-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

final _now = DateTime(2026, 12, 26, 10);

/// UTC as the wall clock of a place [offset] from it.
WallClock _at(Duration offset) => (utc) {
  final there = utc.add(offset);
  return DateTime(
    there.year,
    there.month,
    there.day,
    there.hour,
    there.minute,
    there.second,
  );
};

final _utc = _at(Duration.zero);
final _kolkata = _at(const Duration(hours: 5, minutes: 30));
final _losAngeles = _at(const Duration(hours: -8));

Map<String, Object?> _list(String id, String name, {String? known}) => {
  'id': id,
  'displayName': name,
  'wellknownListName': known ?? 'none',
};

Map<String, Object?> _task(
  String id,
  String title, {
  bool done = false,
  bool important = false,
  String? due,
  String? reminder,
  Map<String, Object?>? recurrence,
  String? body,
  List<(String, bool)> steps = const [],
  List<String> categories = const [],
  bool files = false,
}) => {
  'id': id,
  'title': title,
  'status': done ? 'completed' : 'notStarted',
  'importance': important ? 'high' : 'normal',
  'isReminderOn': reminder != null,
  'createdDateTime': '2026-11-01T08:00:00.1234567Z',
  'lastModifiedDateTime': '2026-11-02T08:00:00.1234567Z',
  if (done)
    'completedDateTime': {
      'dateTime': '2026-11-03T00:00:00.0000000',
      'timeZone': 'UTC',
    },
  if (due != null) 'dueDateTime': {'dateTime': due, 'timeZone': 'UTC'},
  if (reminder != null)
    'reminderDateTime': {'dateTime': reminder, 'timeZone': 'UTC'},
  'recurrence': ?recurrence,
  if (body != null) 'body': {'content': body, 'contentType': 'text'},
  'categories': categories,
  'hasAttachments': files,
  'checklistItems': [
    for (final (i, (name, checked)) in steps.indexed)
      {'id': '$id-s$i', 'displayName': name, 'isChecked': checked},
  ],
};

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// A stand-in for Microsoft Graph's To Do: [lists] and each list's [tasks],
/// served [page] at a time with nextLinks, the way Graph pages them. [fail]
/// answers a request instead, by its number, when it gives a response.
class _Graph {
  _Graph({this.page = 100});

  final int page;
  final List<Map<String, Object?>> lists = [];
  final Map<String, List<Map<String, Object?>>> tasks = {};
  final Map<String, List<Map<String, Object?>>> files = {};
  final List<http.Request> requests = [];
  http.Response? Function(http.Request request, int number)? fail;
  bool closed = false;

  http.Client get client => _Closing(MockClient(_answer), () => closed = true);

  Future<http.Response> _answer(http.Request request) async {
    requests.add(request);
    if (fail?.call(request, requests.length) case final failed?) {
      return failed;
    }
    final path = request.url.pathSegments;
    expect(path.take(4), ['v1.0', 'me', 'todo', 'lists']);
    final skip = int.tryParse(request.url.queryParameters[r'$skip'] ?? '') ?? 0;
    List<Map<String, Object?>>? items;
    if (path.length == 4) {
      items = lists;
    } else if (path.length == 6 && path[5] == 'tasks') {
      items = tasks[path[4]];
      final query = request.url.queryParameters;
      if (query.containsKey(r'$select')) {
        expect(query[r'$expand'], isNull);
      } else {
        expect(query[r'$expand'], 'checklistItems');
      }
    } else if (path.length == 8 && path[7] == 'attachments') {
      items = files[path[6]];
    } else if (path.length == 9) {
      final file = files[path[6]]?.where((f) => f['id'] == path[8]).firstOrNull;
      if (file == null) return http.Response('', 404);
      return _json({
        ...file,
        'contentBytes': base64.encode(utf8.encode('bytes of ${path[8]}')),
      });
    }
    if (items == null) return http.Response('{"error":{}}', 404);
    final end = skip + page < items.length ? skip + page : items.length;
    return _json({
      'value': items.sublist(skip, end),
      if (end < items.length)
        '@odata.nextLink': request.url
            .replace(
              queryParameters: {
                ...request.url.queryParameters,
                r'$skip': '$end',
              },
            )
            .toString(),
    });
  }
}

class _Closing extends http.BaseClient {
  _Closing(this._inner, this._onClose);

  final http.Client _inner;
  final void Function() _onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    _onClose();
    _inner.close();
  }
}

/// Signs in at once, or fails with [fault].
class _Connection implements TodoConnection {
  _Connection(this.graph, {this.wallClock, this.fault});

  final _Graph graph;
  final WallClock? wallClock;
  final Exception? fault;
  final List<Duration> waits = [];

  @override
  Future<TodoReader> open() async {
    if (fault case final fault?) throw fault;
    return GraphTodoReader(
      graph.client,
      'the-token',
      wallClock: wallClock ?? _utc,
      pause: (wait) async => waits.add(wait),
    );
  }

  @override
  Future<void> cancel() async {}
}

/// A sign-in that answers [problem], or a token.
class _SignIn extends CalendarSignIn {
  _SignIn([this.problem]);

  final CalendarAuthProblem? problem;
  CalendarProvider? asked;

  @override
  Future<CalendarTokens> signInOnce(
    CalendarProvider provider, {
    Pkce? pkce,
    String? state,
  }) async {
    asked = provider;
    if (problem case final problem?) throw CalendarAuthException(problem);
    return CalendarTokens(
      accessToken: 'the-token',
      expiresAt: DateTime.utc(2027),
    );
  }
}

Future<ImportRead> _read(_Graph graph, {WallClock? wallClock}) =>
    MicrosoftTodoSource(
      _Connection(graph, wallClock: wallClock),
      now: () => _now,
    ).readHere();

ImportedNote _only(ImportRead read, {bool finished = false}) => read
    .pick!(read.groups.map((g) => g.key).toSet(), finished: finished)
    .single;

/// One list, Home, of [tasks], read as one note.
Future<ImportedNote> _home(
  List<Map<String, Object?>> tasks, {
  WallClock? wallClock,
  bool finished = false,
}) async {
  final graph = _Graph();
  graph.lists.add(_list('L1', 'Home'));
  graph.tasks['L1'] = tasks;
  return _only(await _read(graph, wallClock: wallClock), finished: finished);
}

void main() {
  group('Graph, read straight from Microsoft to this device', () {
    test('every page of lists and of tasks is read, asking To Do alone, '
        'read-only, with the token and in UTC', () async {
      final graph = _Graph(page: 2);
      graph.lists.addAll([for (var i = 0; i < 5; i++) _list('L$i', 'List $i')]);
      graph.tasks['L0'] = [for (var i = 0; i < 5; i++) _task('t$i', 'Task $i')];
      final read = await _read(graph);

      expect(read.groups.map((g) => g.name), [
        for (var i = 0; i < 5; i++) 'List $i',
      ]);
      expect(read.groups.first.open, 5);
      expect(
        read.pick!({'L0'}, finished: false).single.content.text,
        'List 0\n${[for (var i = 0; i < 5; i++) '☐ Task $i'].join('\n')}',
      );
      for (final request in graph.requests) {
        expect(request.method, 'GET');
        expect(request.url.scheme, 'https');
        expect(request.url.host, 'graph.microsoft.com');
        expect(request.url.path, startsWith('/v1.0/me/todo/lists'));
        expect(request.headers['Authorization'], 'Bearer the-token');
        expect(request.headers['Prefer'], 'outlook.timezone="UTC"');
      }
      final pages = graph.requests.map((r) => r.url.path).toList();
      expect(pages.where((p) => p == '/v1.0/me/todo/lists'), hasLength(3));
      expect(
        pages.where((p) => p == '/v1.0/me/todo/lists/L0/tasks'),
        hasLength(3),
      );
    });

    test(
      'a list of 1,000 tasks is one note with every task, in order',
      () async {
        final graph = _Graph(page: 100);
        graph.lists.add(_list('big', 'Everything'));
        graph.tasks['big'] = [
          for (var i = 0; i < 1000; i++)
            _task(
              't$i',
              'Task $i',
              due: i.isEven ? '2027-01-05T00:00:00.0000000' : null,
            ),
        ];
        final read = await _read(graph);
        final note = _only(read);

        expect(read.groups.single.open, 1000);
        expect(note.tasks, 1000);
        final lines = note.content.text.split('\n');
        expect(lines.first, 'Everything');
        expect(lines[1], '☐ Task 0');
        expect(lines.last, '☐ Task 999');
        expect(note.times, hasLength(500));
        expect(
          graph.requests.where((r) => r.url.path.endsWith('/tasks')),
          hasLength(10),
        );
      },
    );

    test('a link to anywhere but Graph is not followed', () async {
      final graph = _Graph();
      graph.fail = (request, n) => n == 1
          ? _json({
              'value': [_list('L1', 'Home')],
              '@odata.nextLink': 'https://example.com/v1.0/me/todo/lists',
            })
          : null;
      graph.tasks['L1'] = [_task('t1', 'Water plants')];
      final read = await _read(graph);
      expect(read.groups.map((g) => g.name), ['Home']);
      expect(graph.requests.map((r) => r.url.host).toSet(), {
        'graph.microsoft.com',
      });
    });

    test('a busy Graph is asked again after the wait it names, at most '
        '30 seconds, and four tries in all', () async {
      final graph = _Graph();
      graph.lists.add(_list('L1', 'Home'));
      graph.tasks['L1'] = [_task('t1', 'Water plants')];
      graph.fail = (request, n) => switch (n) {
        1 => http.Response('', 429, headers: {'retry-after': '2'}),
        2 => http.Response('', 503, headers: {'retry-after': '120'}),
        _ => null,
      };
      final connection = _Connection(graph);
      final read = await MicrosoftTodoSource(
        connection,
        now: () => _now,
      ).readHere();
      expect(read.groups.single.open, 1);
      expect(connection.waits, [
        const Duration(seconds: 2),
        const Duration(seconds: 30),
      ]);

      final down = _Graph()..fail = (_, _) => http.Response('', 503);
      final waiting = _Connection(down);
      await expectLater(
        MicrosoftTodoSource(waiting).readHere(),
        throwsA(isA<ImportUnreachable>()),
      );
      expect(down.requests, hasLength(4));
      expect(waiting.waits, hasLength(3));
      expect(down.closed, isTrue, reason: 'a failed read lets go of it all');
    });

    test('a list deleted while it is read is just empty', () async {
      final graph = _Graph();
      graph.lists.addAll([_list('gone', 'Gone'), _list('L1', 'Home')]);
      graph.tasks['L1'] = [_task('t1', 'Water plants')];
      final read = await _read(graph);
      expect(read.groups.map((g) => (g.name, g.open)), [
        ('Gone', 0),
        ('Home', 1),
      ]);
    });

    test('Graph refusing the account is a work account not allowed', () async {
      final graph = _Graph()..fail = (_, _) => http.Response('', 403);
      await expectLater(_read(graph), throwsA(isA<ImportNotAllowed>()));
    });
  });

  group('the sign-in', () {
    test('asks Microsoft for Tasks.Read alone, with no offline access', () {
      final tasks = CalendarProvider.microsoftTasks;
      expect(tasks.scopes, ['https://graph.microsoft.com/Tasks.Read']);
      expect(tasks.wantedScopes, isEmpty);
      expect(tasks.clientId, CalendarProvider.microsoft.clientId);
      expect(tasks.loopbackHost, CalendarProvider.microsoft.loopbackHost);
      expect(
        CalendarProvider.microsoft.scopes,
        contains('https://graph.microsoft.com/Calendars.Read'),
        reason: 'the Outlook calendar keeps its own sign-in',
      );
    });

    test('opens a reader with the token from a one-off sign-in', () async {
      final signIn = _SignIn();
      final graph = _Graph();
      final reader = await GraphTodoConnection(
        signIn: signIn,
        client: () => graph.client,
      ).open();
      expect(signIn.asked, same(CalendarProvider.microsoftTasks));
      await reader.lists();
      expect(
        graph.requests.single.headers['Authorization'],
        'Bearer the-token',
      );
      await reader.close();
      expect(graph.closed, isTrue);
    });

    for (final (problem, thrown) in [
      (CalendarAuthProblem.cancelled, isA<ImportCancelled>()),
      (CalendarAuthProblem.refused, isA<ImportCancelled>()),
      (CalendarAuthProblem.needsAdmin, isA<ImportNotAllowed>()),
      (CalendarAuthProblem.offline, isA<ImportUnreachable>()),
      (CalendarAuthProblem.failed, isA<ImportSignInFailed>()),
      (CalendarAuthProblem.missingAccess, isA<ImportSignInFailed>()),
    ]) {
      test('a sign-in that ends ${problem.name} says so', () async {
        await expectLater(
          GraphTodoConnection(signIn: _SignIn(problem)).open(),
          throwsA(thrown),
        );
      });
    }
  });

  group('a list as a note', () {
    test('open tasks in To Do’s order, then the finished ones when asked, '
        'each with its steps, notes and importance', () async {
      final graph = _Graph();
      graph.lists.add(_list('L1', 'Groceries'));
      graph.tasks['L1'] = [
        _task('t1', 'Bread', done: true),
        _task(
          't2',
          'Milk',
          important: true,
          body: 'Oat, if they have it\r\nOr soy',
          categories: ['Shop', 'shop', 'Weekly'],
        ),
        _task('t3', 'Dinner', steps: [('Rice', true), ('Beans', false)]),
      ];
      final read = await _read(graph);
      final group = read.groups.single;
      expect(
        (group.open, group.finished),
        (4, 1),
        reason: 'counted as the note counts them, steps too',
      );

      final open = _only(read);
      expect(
        open.content.text,
        'Groceries\n'
        '☐ Milk\n'
        '  Oat, if they have it\n'
        '  Or soy\n'
        '☐ Dinner\n'
        '  ☑ Rice\n'
        '  ☐ Beans',
      );
      expect(open.tags, ['Shop', 'Weekly']);
      expect(open.tasks, 4);
      final milk = open.content.text.indexOf('Milk');
      expect(
        open.content.formats
            .where((f) => f.format == NoteFormat.bold)
            .map((f) => (f.start, f.end)),
        [(milk, milk + 4)],
      );
      expect(open.key, 'microsoft-todo:L1');

      final all = _only(read, finished: true);
      expect(all.content.text, endsWith('  ☐ Beans\n☑ Bread'));
      expect(all.key, open.key, reason: 'one list is one note, either way');
    });

    test('notes written in HTML come across as their words', () async {
      final note = await _home([
        {
          ..._task('t1', 'Paint'),
          'body': {
            'contentType': 'html',
            'content':
                '<html><body><p>Blue &amp; white</p><div>2 &lt; 3</div>'
                '</body></html>',
          },
        },
      ]);
      expect(note.content.text, 'Home\n☐ Paint\n  Blue & white\n  2 < 3');
    });

    test('the Tasks list comes first, and flagged emails stay in Outlook, '
        'counted', () async {
      final graph = _Graph();
      graph.lists.addAll([
        _list('mine', 'Garden'),
        _list('mail', 'Flagged email', known: 'flaggedEmails'),
        _list('tasks', 'Tasks', known: 'defaultList'),
      ]);
      graph.tasks['mine'] = [_task('t1', 'Prune')];
      graph.tasks['mail'] = [
        _task('m1', 'Re: invoice', files: true),
        _task('m2', 'Re: lunch'),
      ];
      graph.tasks['tasks'] = [_task('t2', 'Post a letter')];
      final read = await _read(graph);
      expect(read.groups.map((g) => g.name), ['Tasks', 'Garden']);
      expect(read.notes.map((n) => n.content.text.split('\n').first), [
        'Tasks',
        'Garden',
      ]);
      expect(read.skipped.map((s) => s.reason), [
        ImportSkipReason.flaggedEmail,
        ImportSkipReason.flaggedEmail,
      ]);
      expect(read.skipped.map((s) => s.name), [null, null]);
      final mail = graph.requests.singleWhere(
        (r) => r.url.path == '/v1.0/me/todo/lists/mail/tasks',
      );
      expect(mail.url.queryParameters, {
        r'$select': 'id',
      }, reason: 'only the emails’ ids are asked for: no subject, no steps');
      expect(
        graph.requests.where((r) => r.url.path.contains('attachments')),
        isEmpty,
        reason: 'an email’s files aren’t asked for',
      );
      final everything = read.pick!({
        for (final g in read.groups) g.key,
      }, finished: true);
      for (final note in everything) {
        expect(note.content.text, isNot(contains('Re:')));
      }
      expect(read.groups.map((g) => g.name), isNot(contains('Flagged email')));
    });

    test('even when Graph sends flagged emails whole, only their number is '
        'kept', () async {
      final graph = _Graph();
      graph.lists.add(_list('mail', 'Flagged email', known: 'flaggedEmails'));
      graph.tasks['mail'] = [
        _task('m1', 'Re: salary review', body: 'Private words'),
      ];
      final source = _Connection(graph);
      final reader = await source.open();
      final lists = await reader.lists();
      expect(lists.single.flagged, 1);
      expect(lists.single.tasks, isEmpty);
      expect(lists.single.name, isEmpty);
    });

    test('a task’s files come with it, read with the token until the import '
        'ends, and then not at all', () async {
      final graph = _Graph();
      graph.lists.add(_list('L1', 'Trip'));
      graph.tasks['L1'] = [
        _task('t1', 'Passport', files: true),
        _task('t2', 'Visa'),
      ];
      graph.files['t1'] = [
        {
          'id': 'f1',
          'name': 'scan.pdf',
          'contentType': 'application/pdf',
          'size': 14,
        },
      ];
      final read = await _read(graph);
      final note = _only(read);
      final place = note.content.files.single;
      expect(place.file.name, 'scan.pdf');
      expect(place.file.mime, 'application/pdf');
      expect(utf8.decode(await place.file.read()), 'bytes of f1');
      expect(
        graph.requests.where((r) => r.url.path.contains('attachments')),
        hasLength(2),
        reason: 'Visa has no files, so none are asked for',
      );

      await read.cleanUp!();
      expect(graph.closed, isTrue);
      await expectLater(place.file.read(), throwsA(isA<ImportSignedOut>()));
    });

    test('a list with nothing open, and its finished tasks left behind, is '
        'no note', () async {
      final graph = _Graph();
      graph.lists.add(_list('L1', 'Done'));
      graph.tasks['L1'] = [_task('t1', 'Old', done: true)];
      final read = await _read(graph);
      expect(read.notes, isEmpty);
      expect(_only(read, finished: true).content.text, 'Done\n☑ Old');
    });
  });

  group('dates and times', () {
    test('a due date without a reminder is that day, at 9:00 with no '
        'reminder', () async {
      final note = await _home([
        _task('t1', 'Bins', due: '2027-01-05T00:00:00.0000000'),
      ]);
      final time = note.times.single;
      expect(time.words, 'Bins');
      expect(time.time, TaskTime(DateTime(2027, 1, 5), 9 * 60, alert: false));
      expect(time.time.alert, isFalse);
      expect(time.dayOnly, isTrue);
    });

    test('a due date is the same day in every time zone, whether Graph sends '
        'midnight where it was set or midnight in UTC', () {
      for (final (due, at) in [
        ('2027-01-04T18:30:00.0000000', _kolkata),
        ('2027-01-05T08:00:00.0000000', _losAngeles),
        ('2027-01-05T00:00:00.0000000', _kolkata),
        ('2027-01-05T00:00:00.0000000', _losAngeles),
        ('2027-01-05T00:00:00.0000000', _utc),
      ]) {
        final task = graphTodoTask(_task('t', 'x', due: due), wallClock: at)!;
        expect(task.due, DateTime(2027, 1, 5), reason: due);
      }
    });

    test(
      'a reminder is its time on this device’s clock, and it reminds',
      () async {
        final note = await _home([
          _task(
            't1',
            'Call the bank',
            due: '2027-01-04T18:30:00.0000000',
            reminder: '2027-01-05T03:30:00.0000000',
          ),
        ], wallClock: _kolkata);
        expect(
          note.times.single.time,
          TaskTime(DateTime(2027, 1, 5), 9 * 60, alert: true),
        );
        expect(note.times.single.dayOnly, isFalse);
        expect(note.content.text, 'Home\n☐ Call the bank');
      },
    );

    test('a reminder on another day than the due date rings then, and the '
        'due date and repeat are kept in words', () async {
      final note = await _home([
        _task(
          't1',
          'Tax return',
          due: '2027-01-31T00:00:00.0000000',
          reminder: '2027-01-24T10:00:00.0000000',
          recurrence: {
            'pattern': {
              'type': 'absoluteYearly',
              'interval': 1,
              'month': 1,
              'dayOfMonth': 31,
            },
            'range': {'type': 'noEnd', 'startDate': '2027-01-31'},
          },
        ),
      ]);
      expect(
        note.content.text,
        'Home\n☐ Tax return · Every year · due Sun 31 Jan 2027',
      );
      final time = note.times.single;
      expect(time.time, TaskTime(DateTime(2027, 1, 24), 10 * 60, alert: true));
      expect(time.repeat, isNull, reason: 'it would repeat from the wrong day');
      expect(note.repeatsInWords, 1);
    });

    test(
      'a finished task keeps its date in its words, and gets no time',
      () async {
        final note = await _home([
          _task('t1', 'Boiler', done: true, due: '2026-11-20T00:00:00.0000000'),
        ], finished: true);
        expect(note.content.text, 'Home\n☑ Boiler · Fri 20 Nov');
        expect(note.times, isEmpty);
      },
    );

    test('Graph’s seven-digit fractions are read', () {
      final task = graphTodoTask(_task('t', 'x'), wallClock: _utc)!;
      expect(task.created, DateTime.utc(2026, 11, 1, 8, 0, 0, 123, 456));
    });
  });

  group('repeats', () {
    final due = DateTime(2027, 1, 6);
    Map<String, Object?> every(
      String type, {
      int interval = 1,
      List<String>? days,
      int? dayOfMonth,
      int? month,
      String? index,
      Map<String, Object?>? range,
    }) => {
      'pattern': {
        'type': type,
        'interval': interval,
        'daysOfWeek': ?days,
        'dayOfMonth': ?dayOfMonth,
        'month': ?month,
        'index': ?index,
        'firstDayOfWeek': 'sunday',
      },
      'range': range ?? {'type': 'noEnd', 'startDate': '2027-01-06'},
    };

    Future<ImportedNote> again(Map<String, Object?> recurrence) => _home([
      _task(
        't1',
        'Again',
        due: '2027-01-06T00:00:00.0000000',
        recurrence: recurrence,
      ),
    ]);

    for (final (name, recurrence, rule) in [
      (
        'every 2 days',
        every('daily', interval: 2),
        TaskRepeat(every: RepeatEvery.day, interval: 2, start: due),
      ),
      (
        'every week on Monday, Wednesday and Friday',
        every('weekly', days: ['monday', 'wednesday', 'friday']),
        TaskRepeat(
          every: RepeatEvery.week,
          days: [1, 3, 5],
          start: due,
          weekStart: DateTime.sunday,
        ),
      ),
      (
        'every 3 weeks on Wednesday',
        every('weekly', interval: 3, days: ['wednesday']),
        TaskRepeat(
          every: RepeatEvery.week,
          interval: 3,
          days: [3],
          start: due,
          weekStart: DateTime.sunday,
        ),
      ),
      (
        'every month on the 31st',
        every('absoluteMonthly', dayOfMonth: 31),
        TaskRepeat(every: RepeatEvery.month, monthDay: 31, start: due),
      ),
      (
        'every 2 months on the first Wednesday',
        every(
          'relativeMonthly',
          interval: 2,
          days: ['wednesday'],
          index: 'first',
        ),
        TaskRepeat(
          every: RepeatEvery.month,
          interval: 2,
          nth: const MonthWeekday(1, 3),
          start: due,
        ),
      ),
      (
        'every month on the last Friday',
        every('relativeMonthly', days: ['friday'], index: 'last'),
        TaskRepeat(
          every: RepeatEvery.month,
          nth: const MonthWeekday(-1, 5),
          start: due,
        ),
      ),
      (
        'every year on 29 February',
        every('absoluteYearly', month: 2, dayOfMonth: 29),
        TaskRepeat(every: RepeatEvery.year, start: DateTime(2027, 2, 28)),
      ),
      (
        'every year on the second Tuesday of March',
        every('relativeYearly', month: 3, days: ['tuesday'], index: 'second'),
        TaskRepeat(
          every: RepeatEvery.month,
          interval: 12,
          nth: const MonthWeekday(2, 2),
          start: DateTime(2027, 3, 9),
        ),
      ),
      (
        'every day until 31 January',
        every(
          'daily',
          range: {
            'type': 'endDate',
            'startDate': '2027-01-06',
            'endDate': '2027-01-31',
          },
        ),
        TaskRepeat(
          every: RepeatEvery.day,
          start: due,
          endsOn: DateTime(2027, 1, 31),
        ),
      ),
      (
        'every week, 10 times',
        every(
          'weekly',
          days: ['wednesday'],
          range: {
            'type': 'numbered',
            'startDate': '2027-01-06',
            'numberOfOccurrences': 10,
          },
        ),
        TaskRepeat(
          every: RepeatEvery.week,
          days: [3],
          start: due,
          weekStart: DateTime.sunday,
          endsAfter: 10,
        ),
      ),
      (
        'every 2 days, counted from a start before the due date',
        every(
          'daily',
          interval: 2,
          range: {'type': 'noEnd', 'startDate': '2027-01-02'},
        ),
        TaskRepeat(
          every: RepeatEvery.day,
          interval: 2,
          start: DateTime(2027, 1, 2),
        ),
      ),
    ]) {
      test('$name is a real repeat', () async {
        expect(repeatOfGraph(recurrence, due), rule);
        final note = await again(recurrence);
        expect(note.times.single.repeat, rule);
        expect(note.content.text, 'Home\n☐ Again', reason: 'no words needed');
        expect(note.repeatsInWords, 0);
      });
    }

    for (final (name, recurrence, words) in [
      (
        'every month on the first Monday and Friday',
        every('relativeMonthly', days: ['monday', 'friday'], index: 'first'),
        'Every month on the first Monday and Friday',
      ),
      ('every 150 days', every('daily', interval: 150), 'Every 150 days'),
      ('a pattern Graph adds later', every('hourly'), 'Repeats'),
    ]) {
      test('$name stays in words after the task', () async {
        expect(repeatOfGraph(recurrence, due), isNull);
        final note = await again(recurrence);
        expect(note.content.text, 'Home\n☐ Again · $words');
        expect(note.times.single.words, 'Again · $words');
        expect(note.times.single.repeat, isNull);
        expect(note.repeatsInWords, 1);
      });
    }

    test('a repeat with no due date or reminder stays in words', () {
      final task = graphTodoTask(
        _task('t', 'Stretch', recurrence: every('daily')),
        wallClock: _utc,
      )!;
      expect(task.rule, isNull);
      expect(task.repeat, 'Every day');
    });
  });

  group('the import', () {
    late Directory temp;
    late NotesStore notes;
    late FolderStore folders;
    late TaskLibrary library;
    late _Graph graph;

    setUp(() async {
      final store = _MemoryStore();
      temp = await Directory.systemTemp.createTemp('kapy-todo-import');
      notes = NotesStore(store, blobs: BlobStore(directory: temp));
      await notes.load();
      folders = FolderStore(store);
      library = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      );
      await library.load();
      graph = _Graph(page: 3);
    });

    tearDown(() async {
      library.dispose();
      await temp.delete(recursive: true);
    });

    ImportSession session({ImportLimits? limits, Exception? fault}) {
      final made = ImportSession(
        notes: notes,
        folders: folders,
        tasks: library,
        limits: () => limits ?? const ImportLimits(maxFileBytes: 1 << 20),
        sources: [
          MicrosoftTodoSource(
            _Connection(graph, fault: fault),
            now: () => _now,
          ),
        ],
        now: () => _now,
      );
      addTearDown(made.dispose);
      return made;
    }

    Future<ImportSession> read({ImportLimits? limits, Exception? fault}) async {
      final made = session(limits: limits, fault: fault);
      await made.read(const [], app: ImportApp.microsoftTodo);
      return made;
    }

    void lists() {
      graph.lists.addAll([
        _list('tasks', 'Tasks', known: 'defaultList'),
        _list('L1', 'Groceries'),
        _list('L2', 'Done list'),
      ]);
      graph.tasks['tasks'] = [
        _task(
          't1',
          'Bins',
          due: '2027-01-06T00:00:00.0000000',
          recurrence: {
            'pattern': {
              'type': 'weekly',
              'interval': 1,
              'daysOfWeek': ['wednesday'],
            },
            'range': {'type': 'noEnd', 'startDate': '2027-01-06'},
          },
        ),
        _task('t2', 'Old', done: true),
      ];
      graph.tasks['L1'] = [_task('t3', 'Milk'), _task('t4', 'Eggs')];
      graph.tasks['L2'] = [_task('t5', 'Gone', done: true)];
    }

    test('lists with something open start picked; finished tasks come only '
        'when asked', () async {
      lists();
      final here = await read();
      expect(here.stage, ImportStage.preview);
      expect(here.groups.map((g) => (g.name, g.open, g.finished)), [
        ('Tasks', 1, 1),
        ('Groceries', 2, 0),
        ('Done list', 0, 1),
      ]);
      expect(here.picked, {'tasks', 'L1'});
      expect(here.canPick('L2'), isFalse);
      expect(here.plan!.noteTotal, 2);
      expect(here.plan!.taskTotal, 3);

      here.pickGroup('L1', picked: false);
      expect(here.plan!.noteTotal, 1);
      here.bringFinished(true);
      expect(here.canPick('L2'), isTrue);
      here.pickGroup('L2', picked: true);
      expect(here.plan!.noteTotal, 2);
      expect(here.plan!.taskTotal, 3);
    });

    test('written, an open dated task gets its time and repeat, the sign-in '
        'is let go, and To Do is only read', () async {
      lists();
      final here = await read();
      await here.write();
      expect(here.stage, ImportStage.done);
      expect(here.result!.made, hasLength(2));
      expect(graph.closed, isTrue);
      expect(graph.requests.every((r) => r.method == 'GET'), isTrue);

      final bins = library.index.entries.singleWhere((e) => e.time.v != null);
      expect(bins.time.v, TaskTime(DateTime(2027, 1, 6), 9 * 60, alert: false));
      expect(
        bins.repeat.v,
        TaskRepeat(
          every: RepeatEvery.week,
          days: [3],
          start: DateTime(2027, 1, 6),
          weekStart: DateTime.sunday,
        ),
      );
      expect(
        folders.tree.folders.map((f) => f.name),
        contains('From Microsoft To Do'),
      );
    });

    test('run twice, it brings nothing twice: the lists already here start '
        'unpicked and can’t be picked', () async {
      lists();
      final first = await read();
      await first.write();
      final made = notes.notes.length;

      graph.lists.add(_list('L3', 'New list'));
      graph.tasks['L3'] = [_task('t6', 'New one')];
      final again = await read();
      expect(again.picked, {'L3'});
      expect(again.alreadyHere('tasks'), isTrue);
      expect(again.alreadyHere('L1'), isTrue);
      expect(again.alreadyHere('L3'), isFalse);
      again.pickGroup('L1', picked: true);
      expect(again.picked, {'L3'});
      await again.write();
      expect(notes.notes, hasLength(made + 1));
    });

    test('the lists’ counts add up to the tasks the import says it brings, '
        'steps included', () async {
      graph.lists.addAll([_list('L1', 'Trip'), _list('L2', 'Home')]);
      graph.tasks['L1'] = [
        _task('t1', 'Pack', steps: [('Socks', true), ('Charger', false)]),
        _task('t2', 'Visa', done: true, steps: [('Photo', true)]),
      ];
      graph.tasks['L2'] = [_task('t3', 'Bins')];
      final here = await read();
      int total() => here.groups
          .where((g) => here.picked.contains(g.key))
          .fold(0, (sum, g) => sum + g.open + (here.finished ? g.finished : 0));
      expect(total(), 4);
      expect(here.plan!.taskTotal, total());
      here.bringFinished(true);
      expect(total(), 6);
      expect(here.plan!.taskTotal, total());
    });

    test('a time goes to the open task its words name, never a finished '
        'one with the same words', () async {
      final note = notes.create(body: 'Home\n☑ Bins\n☐ Bins');
      final timed = await timeImportedTasks(library, {
        note.id: [
          ImportedTaskTime(
            'Bins',
            TaskTime(DateTime(2027, 1, 6), 9 * 60, alert: false),
          ),
        ],
      });
      expect(timed, 1);
      final entry = library.index.entries.singleWhere((e) => e.time.v != null);
      final doc = library.docs.get(note.id)!.doc;
      final lines = taskLines(doc.text);
      expect(lines[taskLineIndex(doc, lines, entry.anchor)].done, isFalse);
    });

    test(
      'on Free, past 20 notes the rest can be read but not edited',
      () async {
        for (var i = 0; i < 25; i++) {
          graph.lists.add(_list('L$i', 'List $i'));
          graph.tasks['L$i'] = [_task('t$i', 'Task $i')];
        }
        final here = await read(
          limits: const ImportLimits(maxFileBytes: 1 << 20, noteLimit: 20),
        );
        expect(here.plan!.noteTotal, 25);
        expect(here.plan!.readOnly, 5);
      },
    );

    test('no lists, or only empty ones, is nothing to import', () async {
      expect((await read()).problem, ImportProblem.nothing);
      graph.lists.add(_list('L1', 'Empty'));
      expect((await read()).problem, ImportProblem.nothing);
    });

    test('a sign-in that runs out halfway stops the read, says so, and '
        'keeps nothing', () async {
      lists();
      graph.fail = (request, n) => request.url.path.endsWith('/L1/tasks')
          ? http.Response('', 401)
          : null;
      final here = await read();
      expect(here.problem, ImportProblem.signedOut);
      expect(here.stage, isNull);
      expect(here.plan, isNull);
      expect(notes.notes, isEmpty);
      expect(graph.closed, isTrue);
    });

    test('the network lost halfway says it can’t reach Microsoft, and keeps '
        'nothing', () async {
      lists();
      graph.fail = (request, n) {
        if (request.url.path.endsWith('/L1/tasks')) {
          throw const SocketException('gone');
        }
        return null;
      };
      final here = await read();
      expect(here.problem, ImportProblem.unreachable);
      expect(notes.notes, isEmpty);
      expect(graph.closed, isTrue);
    });

    test('a sign-in closed is no problem, just back to the apps', () async {
      final here = await read(
        fault: const ImportCancelled(ImportApp.microsoftTodo),
      );
      expect(here.problem, isNull);
      expect(here.stage, isNull);
    });

    test('a refused work account is a problem of its own', () async {
      final here = await read(
        fault: const ImportNotAllowed(ImportApp.microsoftTodo),
      );
      expect(here.problem, ImportProblem.notAllowed);
    });

    test('nothing read is logged: no list name, no task, no token', () async {
      lists();
      graph.lists.add(_list('secret-list', 'Secret list'));
      graph.tasks['secret-list'] = [_task('s1', 'Secret task')];
      graph.lists.add(_list('mail', 'Flagged email', known: 'flaggedEmails'));
      graph.tasks['mail'] = [_task('m1', 'Secret email')];
      final logs = <String>[];
      final was = debugPrint;
      debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
      addTearDown(() => debugPrint = was);

      final here = await read();
      expect(
        here.plan!.writing.where(
          (e) => e.note.content.text.contains('Secret email'),
        ),
        isEmpty,
        reason: 'a flagged email’s title never reaches the plan',
      );
      await here.write();
      expect(
        notes.notes.where((n) => n.body.contains('Secret email')),
        isEmpty,
      );
      graph.fail = (request, n) => http.Response('', 401);
      await read();

      expect(logs, isNotEmpty, reason: 'the 401 is told, by its number');
      for (final line in logs) {
        for (final secret in [
          'Secret',
          'secret-list',
          'Groceries',
          'Milk',
          'Bins',
          'the-token',
        ]) {
          expect(line, isNot(contains(secret)));
        }
      }
    });
  });
}
