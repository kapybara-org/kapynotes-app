import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../calendar/calendar_oauth.dart';
import '../calendar/outlook_calendar.dart' show graphLink;
import 'import_model.dart';
import 'repeats.dart';
import 'sources/microsoft_todo.dart';

/// A UTC moment as this device's clock shows it; a test passes another
/// place's.
typedef WallClock = DateTime Function(DateTime utc);

DateTime _localWall(DateTime utc) => utc.toLocal();

/// Waits [delay]; a test passes one that doesn't.
typedef GraphPause = Future<void> Function(Duration delay);

Future<void> _pause(Duration delay) => Future<void>.delayed(delay);

/// Signs in to Microsoft for To Do alone: Tasks.Read, once, with no
/// refresh token asked for, so the sign-in ends with the import. Outlook's
/// calendar connection is a sign-in of its own, which this leaves alone.
class GraphTodoConnection implements TodoConnection {
  GraphTodoConnection({CalendarSignIn? signIn, http.Client Function()? client})
    : _signIn = signIn ?? CalendarSignIn(),
      _client = client ?? http.Client.new;

  static bool get configured => CalendarProvider.microsoftTasks.configured;

  final CalendarSignIn _signIn;
  final http.Client Function() _client;

  @override
  Future<TodoReader> open() async {
    const app = ImportApp.microsoftTodo;
    final CalendarTokens tokens;
    try {
      tokens = await _signIn.signInOnce(CalendarProvider.microsoftTasks);
    } on CalendarAuthException catch (e) {
      throw switch (e.problem) {
        CalendarAuthProblem.cancelled ||
        CalendarAuthProblem.refused => const ImportCancelled(app),
        CalendarAuthProblem.needsAdmin => const ImportNotAllowed(app),
        CalendarAuthProblem.offline => const ImportUnreachable(app),
        _ => const ImportSignInFailed(app),
      };
    }
    return GraphTodoReader(_client(), tokens.accessToken);
  }

  @override
  Future<void> cancel() => _signIn.cancel();
}

/// Reads To Do's lists through Microsoft Graph (`/me/todo/lists`, each
/// list's tasks with their steps, and the files of tasks that have some),
/// straight from Microsoft to this device. Holds the access token in memory
/// only, until [close]; a 401 means the sign-in ran out, and there's no
/// refresh token to renew it. Nothing it reads is logged.
class GraphTodoReader implements TodoReader {
  GraphTodoReader(
    this._client,
    String token, {
    this.wallClock = _localWall,
    this.pause = _pause,
  }) : _token = token;

  final http.Client _client;
  String? _token;
  final WallClock wallClock;
  final GraphPause pause;

  static const String host = 'graph.microsoft.com';
  static const int _tries = 4;
  static const Duration _maxWait = Duration(seconds: 30);

  /// Times in UTC, which [WallClock] then puts on this device's clock.
  static const Map<String, String> _prefer = {
    'Prefer': 'outlook.timezone="UTC"',
  };

  static Uri _uri(List<String> path, [Map<String, String>? query]) => Uri(
    scheme: 'https',
    host: host,
    pathSegments: ['v1.0', 'me', 'todo', ...path],
    queryParameters: query,
  );

  @override
  Future<List<TodoList>> lists({
    void Function(int done, int total)? progress,
  }) async {
    final raw = await _all(_uri(['lists']));
    progress?.call(0, raw.length);
    final lists = <TodoList>[];
    for (final (i, list) in raw.indexed) {
      final id = list['id'];
      if (id is! String || id.isEmpty) continue;
      final kind = switch (list['wellknownListName']) {
        'defaultList' => TodoListKind.tasks,
        'flaggedEmails' => TodoListKind.flaggedEmail,
        _ => TodoListKind.made,
      };
      final name = list['displayName'];
      if (kind == TodoListKind.flaggedEmail) {
        // Flagged emails stay in Outlook: only their number is asked for
        // and kept, never what they say.
        final ids = await _all(
          _uri(['lists', id, 'tasks'], {r'$select': 'id'}),
          missingIsEmpty: true,
        );
        lists.add(TodoList(id: id, name: '', kind: kind, flagged: ids.length));
        progress?.call(i + 1, raw.length);
        continue;
      }
      final tasks = <TodoTask>[];
      for (final item in await _all(
        _uri(['lists', id, 'tasks'], {r'$expand': 'checklistItems'}),
        missingIsEmpty: true,
      )) {
        final task = await _task(id, item);
        if (task != null) tasks.add(task);
      }
      lists.add(
        TodoList(
          id: id,
          name: name is String ? name : '',
          kind: kind,
          tasks: tasks,
        ),
      );
      progress?.call(i + 1, raw.length);
    }
    return lists;
  }

  Future<TodoTask?> _task(String listId, Map<String, Object?> json) async {
    final task = graphTodoTask(json, wallClock: wallClock);
    final id = json['id'];
    if (task == null || json['hasAttachments'] != true || id is! String) {
      return task;
    }
    final attached = <ImportedFile>[];
    for (final file in await _all(
      _uri(['lists', listId, 'tasks', id, 'attachments']),
      missingIsEmpty: true,
    )) {
      final fileId = file['id'];
      final name = file['name'];
      final size = file['size'];
      if (fileId is! String || name is! String) continue;
      final type = file['contentType'];
      attached.add(
        ImportedFile(
          name: name,
          mime: type is String && type.contains('/')
              ? type
              : 'application/octet-stream',
          size: size is int ? size : 0,
          read: () => _bytes(
            _uri(['lists', listId, 'tasks', id, 'attachments', fileId]),
          ),
        ),
      );
    }
    return TodoTask(
      title: task.title,
      done: task.done,
      important: task.important,
      notes: task.notes,
      due: task.due,
      reminder: task.reminder,
      rule: task.rule,
      repeat: task.repeat,
      created: task.created,
      modified: task.modified,
      completed: task.completed,
      categories: task.categories,
      steps: task.steps,
      files: attached,
    );
  }

  Future<Uint8List> _bytes(Uri uri) async {
    final body = await _get(uri);
    final content = body['contentBytes'];
    if (content is! String) {
      throw const ImportUnreachable(ImportApp.microsoftTodo);
    }
    try {
      return base64.decode(content);
    } on FormatException {
      throw const ImportUnreachable(ImportApp.microsoftTodo);
    }
  }

  /// Every item of a collection, page after page. A collection that isn't
  /// there (a list deleted while it was read) is empty when
  /// [missingIsEmpty].
  Future<List<Map<String, Object?>>> _all(
    Uri first, {
    bool missingIsEmpty = false,
  }) async {
    final items = <Map<String, Object?>>[];
    Uri? next = first;
    while (next != null) {
      final Map<String, Object?> body;
      try {
        body = await _get(next);
      } on _Missing {
        if (missingIsEmpty) return items;
        rethrow;
      }
      final values = body['value'];
      if (values is List) {
        for (final item in values) {
          if (item is Map<String, Object?>) items.add(item);
        }
      }
      next = graphLink(body['@odata.nextLink']);
    }
    return items;
  }

  Future<Map<String, Object?>> _get(Uri uri) async {
    const app = ImportApp.microsoftTodo;
    for (var attempt = 1; ; attempt++) {
      final token = _token;
      if (token == null) throw const ImportSignedOut(app);
      final http.Response response;
      try {
        response = await _client
            .get(
              uri,
              headers: {
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                ..._prefer,
              },
            )
            .timeout(const Duration(seconds: 30));
      } on TimeoutException {
        throw const ImportUnreachable(app);
      } on SocketException {
        throw const ImportUnreachable(app);
      } on http.ClientException {
        throw const ImportUnreachable(app);
      }
      final status = response.statusCode;
      if (status == 200) {
        try {
          final body = jsonDecode(response.body);
          if (body is Map<String, Object?>) return body;
        } on FormatException {
          // Said below.
        }
        throw const ImportUnreachable(app);
      }
      if ((status == 429 || status >= 500) && attempt < _tries) {
        await pause(_waitFor(response, attempt));
        continue;
      }
      debugPrint('KapyNotes: Microsoft To Do answered $status');
      throw switch (status) {
        401 => const ImportSignedOut(app),
        403 => const ImportNotAllowed(app),
        404 => const _Missing(),
        _ => const ImportUnreachable(app),
      };
    }
  }

  static Duration _waitFor(http.Response response, int attempt) {
    final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
    if (retryAfter != null && retryAfter >= 0) {
      final wait = Duration(seconds: retryAfter);
      return wait > _maxWait ? _maxWait : wait;
    }
    final base = Duration(milliseconds: 1000 * pow(2, attempt - 1).toInt());
    return base + Duration(milliseconds: Random().nextInt(500));
  }

  @override
  Future<void> close() async {
    _token = null;
    _client.close();
  }
}

class _Missing implements Exception {
  const _Missing();
}

/// A Graph dateTimeTimeZone, asked for in UTC, as the UTC moment it names.
DateTime? _graphUtc(Object? raw) {
  if (raw is! Map) return null;
  final text = raw['dateTime'];
  if (text is! String) return null;
  final m = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?',
  ).firstMatch(text);
  if (m == null) return null;
  final [y, mo, d, h, mi] = [
    for (var i = 1; i <= 5; i++) int.parse(m.group(i)!),
  ];
  return DateTime.utc(y, mo, d, h, mi, int.tryParse(m.group(6) ?? '') ?? 0);
}

/// An ISO moment from Graph, whose fractions can run to seven digits.
DateTime? _graphMoment(Object? raw) {
  if (raw is! String) return null;
  return DateTime.tryParse(
    raw.replaceFirstMapped(RegExp(r'\.(\d{6})\d+'), (m) => '.${m.group(1)}'),
  )?.toUtc();
}

String _plainBody(Object? body) {
  if (body is! Map) return '';
  final content = body['content'];
  if (content is! String) return '';
  if (body['contentType'] != 'html') return content.replaceAll('\r\n', '\n');
  return content
      .replaceAll(
        RegExp(r'<br\s*/?>|</p>|</div>|</li>', caseSensitive: false),
        '\n',
      )
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
}

/// A Graph todoTask as a [TodoTask], its files still to be listed; null for
/// one with no title. To Do keeps a due date as midnight where it was set,
/// sent in UTC, so the day is the one nearest that midnight on [wallClock];
/// a reminder is the moment it rings.
TodoTask? graphTodoTask(
  Map<String, Object?> json, {
  WallClock wallClock = _localWall,
}) {
  final title = json['title'];
  if (title is! String || title.trim().isEmpty) return null;
  final dueUtc = _graphUtc(json['dueDateTime']);
  DateTime? due;
  if (dueUtc != null) {
    final near = wallClock(dueUtc).add(const Duration(hours: 12));
    due = DateTime(near.year, near.month, near.day);
  }
  final reminderUtc = json['isReminderOn'] == true
      ? _graphUtc(json['reminderDateTime'])
      : null;
  final reminder = reminderUtc == null ? null : wallClock(reminderUtc);
  final recurrence = json['recurrence'];
  final ruleDay =
      due ??
      (reminder == null
          ? null
          : DateTime(reminder.year, reminder.month, reminder.day));
  final rule = recurrence is Map && ruleDay != null
      ? repeatOfGraph(recurrence, ruleDay)
      : null;
  final steps = json['checklistItems'];
  final categories = json['categories'];
  return TodoTask(
    title: title,
    done: json['status'] == 'completed',
    important: json['importance'] == 'high',
    notes: _plainBody(json['body']),
    due: due,
    reminder: reminder == null
        ? null
        : DateTime(
            reminder.year,
            reminder.month,
            reminder.day,
            reminder.hour,
            reminder.minute,
          ),
    rule: rule,
    repeat: recurrence is Map ? graphRepeatWords(recurrence) : null,
    created: _graphMoment(json['createdDateTime']),
    modified: _graphMoment(json['lastModifiedDateTime']),
    completed: _graphUtc(json['completedDateTime']),
    categories: [
      if (categories is List)
        for (final c in categories)
          if (c is String) c,
    ],
    steps: [
      if (steps is List)
        for (final step in steps)
          if (step is Map && step['displayName'] is String)
            TodoStep(
              step['displayName'] as String,
              done: step['isChecked'] == true,
            ),
    ],
  );
}
