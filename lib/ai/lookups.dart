import 'dart:convert';

import '../calc/engine.dart';
import '../data/folders.dart';
import '../data/note.dart';
import '../mcp/mcp_library.dart';
import '../mcp/mcp_tools.dart';
import 'answer_handles.dart';
import 'kapy_ai.dart';
import 'kapy_pages.dart' show withoutDraftMarks;
import 'retrieval.dart';

/// One lookup Kapy AI Cloud's model asked the device for: [arguments] is a
/// JSON object as text.
typedef LookupCall = ({String id, String name, String arguments});

/// What the device found for the call with the same [id], as the model reads
/// it.
typedef LookupResult = ({String id, String content});

/// The lookups Kapy AI Cloud's model may ask for, all read-only, all run here
/// (KAP-1050). They read the same library connected assistants do, so a
/// Hidden note, and a notebook or tag only Hidden or deleted notes carry, is
/// never found, read or named, and nothing can be changed.
///
/// One question keeps one [KapyLookups]: the short refs it hands out ("n1")
/// stand for the same notes across its rounds, and what it read becomes the
/// answer's sources.
class KapyLookups {
  KapyLookups({
    required this.library,
    required this.chats,
    required this.now,
    required this.engine,
  }) : _tools = McpTools(library);

  final McpLibrary library;
  final List<KapyChat> Function() chats;
  final DateTime Function() now;
  final CalcEngine? Function() engine;
  final McpTools _tools;

  /// The lookups the server may ask for. Any other name is no lookup.
  static const Set<String> names = {
    'find_notes',
    'read_notes',
    'list_tasks',
    'find_chats',
    'calculate',
  };

  /// The contract's caps: calls a round, rounds a question, characters of
  /// one round's results and of every round's.
  static const int callsMax = 6;
  static const int roundsMax = 4;
  static const int roundChars = 48000;
  static const int totalChars = 160000;

  /// The most notebook and tag names the library sends, each.
  static const int namesMax = 100;
  static const int nameChars = 200;

  /// What each note read past what fits shrinks to, so a month never drops a
  /// day; and the longest one note is read whole.
  static const int digestChars = 700;
  static const int wholeChars = 12000;

  final Map<String, String> _idOf = {};
  final Map<String, String> _refOf = {};

  /// The notes the lookups read, by id, oldest read first.
  final Map<String, Note> read = {};

  /// The chats the lookups found something in, by id.
  final Set<String> chatsRead = {};

  /// [noteId]'s short ref for this question, the same each time.
  String refOf(String noteId) => _refOf[noteId] ??= () {
    final ref = 'n${_refOf.length + 1}';
    _idOf[ref] = noteId;
    return ref;
  }();

  /// The note [ref] stands for, when this question gave it.
  String? noteOf(String ref) => _idOf[ref];

  /// What the model is told of the library: today, how many notes there are,
  /// and the names of the notebooks and tags a note it may read carries. The
  /// same for every round of the question, which the server checks.
  Map<String, Object?> overview() => _overview ??= _overviewNow();
  Map<String, Object?>? _overview;

  Map<String, Object?> _overviewNow() {
    final visible = library.list(place: McpPlace.notesAndArchive);
    final folders = library.folders?.tree;
    final notebooks = <String>{};
    final tags = <String>{};
    for (final note in visible) {
      final at = folders?.folderOf(note.id);
      if (at != null) {
        if (folders!.byId(at)?.name case final name?) notebooks.add(name);
      }
      for (final tag in library.tagsOf(note)) {
        tags.add(tag.name.v);
      }
    }
    List<String> names(Set<String> all) => [
      for (final name in all)
        if (name.trim().isNotEmpty && name.length <= nameChars) name,
    ].take(namesMax).toList();
    return {
      'today': _iso(now()),
      'notes': visible.length,
      'notebooks': names(notebooks),
      'tags': names(tags),
    };
  }

  /// Runs one round's [calls] in order, within [room] characters for all
  /// their results, telling [shown] the line the person sees as each runs.
  Future<List<LookupResult>> run(
    List<LookupCall> calls, {
    required int room,
    void Function(String line)? shown,
  }) async {
    final results = <LookupResult>[];
    var left = room < roundChars ? room : roundChars;
    for (final (index, call) in calls.indexed) {
      final share = left ~/ (calls.length - index);
      final (:result, :line) = await _one(call, share);
      shown?.call(line);
      final content = result.length <= share
          ? result
          : '${result.substring(0, share < 1 ? 0 : share - 1)}…';
      left -= content.length;
      results.add((id: call.id, content: content));
    }
    return results;
  }

  Future<({String result, String line})> _one(LookupCall call, int room) async {
    Map<String, Object?> args;
    try {
      final decoded = jsonDecode(
        call.arguments.isEmpty ? '{}' : call.arguments,
      );
      args = decoded is Map ? decoded.cast<String, Object?>() : {};
    } catch (_) {
      args = {};
    }
    try {
      return switch (call.name) {
        'find_notes' => _find(args),
        'read_notes' => _read(args, room),
        'list_tasks' => await _tasks(args),
        'find_chats' => _chats(args, room),
        'calculate' => _calculate(args),
        _ => (result: _error('no such lookup'), line: _looking),
      };
    } on McpRefusal catch (refusal) {
      return (result: _error(refusal.message), line: _looking);
    }
  }

  static const String _looking = 'Looking through your notes';

  static String _error(String message) => jsonEncode({'error': message});

  String? _text(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  DateTime? _day(Map<String, Object?> args, String key) {
    final value = _text(args, key);
    if (value == null || value.length < 10) return null;
    final day = DateTime.tryParse(value.substring(0, 10));
    return day == null ? null : DateTime(day.year, day.month, day.day);
  }

  String? _folderId(Map<String, Object?> args) {
    final name = _text(args, 'notebook');
    if (name == null) return null;
    final want = name.toLowerCase();
    final visible = overview()['notebooks']! as List<String>;
    for (final folder in library.folders?.tree.folders ?? const <Folder>[]) {
      if (folder.name.toLowerCase() == want && visible.contains(folder.name)) {
        return folder.id;
      }
    }
    throw McpRefusal(
      'No notebook called "$name". Notebooks: ${visible.join(', ')}.',
    );
  }

  List<String> _tagNames(Map<String, Object?> args) => [
    if (_text(args, 'tag') case final tag?) tag.replaceFirst('#', ''),
  ];

  String _notebookOf(Note note) {
    final tree = library.folders?.tree;
    final at = tree?.folderOf(note.id);
    return at == null ? '' : (tree!.byId(at)?.name ?? '');
  }

  List<Note> _pool(Map<String, Object?> args) => library.list(
    place: McpPlace.notesAndArchive,
    folderId: _folderId(args),
    tagNames: _tagNames(args),
    from: _day(args, 'from'),
    to: _day(args, 'to'),
  );

  ({String result, String line}) _find(Map<String, Object?> args) {
    final words = _text(args, 'words') ?? '';
    final limit = switch (args['limit']) {
      final num n => n.toInt().clamp(1, 40),
      _ => 15,
    };
    final pool = _pool(args);
    List<Note> ranked;
    if (words.isEmpty) {
      ranked = pool
        ..sort((a, b) {
          final day = library.dayOf(b).compareTo(library.dayOf(a));
          return day != 0 ? day : b.updatedAt.compareTo(a.updatedAt);
        });
    } else {
      final allowed = {for (final note in pool) note.id: note};
      final found = retrieve(
        store: library.notes,
        question: words,
        budget: const RetrievalBudget(
          notes: 200,
          chars: 1 << 30,
          charsPerNote: 1,
        ),
      );
      ranked = [for (final hit in found.notes) ?allowed[hit.id]];
    }
    final page = ranked.take(limit).toList();
    final line = words.isNotEmpty
        ? 'Looking for “$words”'
        : _text(args, 'notebook') != null
        ? 'Looking in ${_text(args, 'notebook')}'
        : _text(args, 'tag') != null
        ? 'Looking at #${_tagNames(args).first}'
        : _day(args, 'from') != null || _day(args, 'to') != null
        ? 'Looking at ${_span(_day(args, 'from'), _day(args, 'to'))}'
        : _looking;
    return (
      result: jsonEncode({
        'found': ranked.length,
        'notes': [
          for (final note in page)
            {
              'ref': refOf(note.id),
              'title': note.title,
              'day': _iso(library.dayOf(note)),
              if (_notebookOf(note) case final notebook
                  when notebook.isNotEmpty)
                'notebook': notebook,
              if (library.tagsOf(note) case final tags when tags.isNotEmpty)
                'tags': [for (final tag in tags) tag.name.v],
              'snippet': _snippet(note, words),
            },
        ],
        if (ranked.length > page.length) 'more': ranked.length - page.length,
      }),
      line: line,
    );
  }

  String _snippet(Note note, String words) {
    final lines = library
        .bodyOf(note)
        .split('\n')
        .skip(1)
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return '';
    final terms = questionTerms(words);
    final hit = lines.firstWhere(
      (line) => terms.any((term) => line.toLowerCase().contains(term)),
      orElse: () => lines.take(2).join(' / '),
    );
    return hit.length > 160 ? '${hit.substring(0, 160)}…' : hit;
  }

  /// [note]'s words with what the calculator shows beside each line.
  String _withResults(Note note) {
    final body = library.bodyOf(note);
    final results = library.resultsOf(note);
    if (results.isEmpty) return body;
    return [
      for (final (index, line) in body.split('\n').indexed)
        switch (results[index + 1]) {
          final result? => '$line  → $result',
          null => line,
        },
    ].join('\n');
  }

  Note? _noteFor(String ref) {
    final id = _idOf[ref];
    if (id == null) return null;
    try {
      return library.read(id);
    } on McpRefusal {
      return null;
    }
  }

  ({String result, String line}) _read(Map<String, Object?> args, int room) {
    final refs = [
      for (final ref
          in (args['refs'] is List ? args['refs']! as List : const []))
        if (ref is String) ref.trim(),
    ];
    final picked = <Note>[];
    final missing = <String>[];
    if (refs.isNotEmpty) {
      for (final ref in refs.take(40)) {
        final note = _noteFor(ref);
        if (note == null) {
          missing.add(ref);
        } else if (!picked.any((each) => each.id == note.id)) {
          picked.add(note);
        }
      }
    } else {
      picked.addAll(
        _pool(args)
          ..sort((a, b) => library.dayOf(a).compareTo(library.dayOf(b))),
      );
    }
    // Room for the JSON around each note.
    var left = room - 200 - picked.length * 160;
    final out = <Map<String, Object?>>[];
    for (final (index, note) in picked.indexed) {
      final text = _withResults(note);
      final after = picked.length - index - 1;
      final whole =
          text.length <= wholeChars &&
          text.length <= left - after * digestChars;
      final share = after + 1 == 0 ? left : left ~/ (after + 1);
      final size = whole
          ? text.length
          : (share < digestChars ? share : digestChars).clamp(0, text.length);
      if (size <= 0) break;
      final piece = size >= text.length ? text : '${text.substring(0, size)}…';
      left -= piece.length;
      read[note.id] = note;
      out.add({
        'ref': refOf(note.id),
        'title': note.title,
        'day': _iso(library.dayOf(note)),
        'edited': note.updatedAt.toUtc().toIso8601String(),
        if (_notebookOf(note) case final notebook when notebook.isNotEmpty)
          'notebook': notebook,
        if (piece.length < text.length) 'digest': true,
        'text': piece,
      });
    }
    return (
      result: jsonEncode({
        'notes': out,
        if (out.length < picked.length) 'not_read': picked.length - out.length,
        if (missing.isNotEmpty) 'not_found': missing,
      }),
      line: out.length == 1
          ? 'Reading “${out.single['title']}”'
          : 'Reading ${out.length} notes',
    );
  }

  Future<({String result, String line})> _tasks(
    Map<String, Object?> args,
  ) async {
    final status = switch (args['status']) {
      'done' => 'done',
      'all' => 'all',
      _ => 'open',
    };
    final outcome = await _tools.call('list_tasks', {
      'status': status,
      'query': ?_text(args, 'words'),
      'from': ?_text(args, 'from'),
      'to': ?_text(args, 'to'),
      'limit': 80,
    }, level: McpLevel.read);
    return (
      result: jsonEncode(outcome.output ?? {'error': outcome.error}),
      line: 'Looking at your to-dos',
    );
  }

  ({String result, String line}) _chats(Map<String, Object?> args, int room) {
    final words = _text(args, 'words') ?? '';
    final terms = questionTerms(words);
    final from = _day(args, 'from');
    final to = _day(args, 'to');
    final hits = <Map<String, Object?>>[];
    var left = room - 200;
    final all = [...chats()]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    for (final chat in all) {
      if (from != null && chat.updatedAt.isBefore(from)) continue;
      if (to != null &&
          chat.createdAt.isAfter(to.add(const Duration(days: 1)))) {
        continue;
      }
      final messages = chat.messages;
      final pick = <int>{};
      for (final (index, message) in messages.indexed) {
        if (terms.isEmpty ||
            chatMatches('${chat.title}\n${message.text}', terms) > 0) {
          pick.add(index);
          if (message.role == KapyRole.user && index + 1 < messages.length) {
            pick.add(index + 1);
          }
        }
      }
      if (pick.isEmpty) continue;
      final said = [
        for (final index in (pick.toList()..sort()).take(12))
          if (AnswerHandles.forModel(withoutDraftMarks(messages[index].text))
              case final text)
            {
              'role': messages[index].role.name,
              'text': text.length > 800 ? '${text.substring(0, 800)}…' : text,
            },
      ];
      final hit = {
        'chat': chat.title,
        'day': _iso(chat.updatedAt),
        'messages': said,
      };
      final size = jsonEncode(hit).length;
      if (size > left) break;
      left -= size;
      hits.add(hit);
      chatsRead.add(chat.id);
      if (hits.length >= 5) break;
    }
    return (
      result: jsonEncode({'chats': hits}),
      line: words.isEmpty
          ? 'Looking through your chats'
          : 'Looking for “$words” in your chats',
    );
  }

  ({String result, String line}) _calculate(Map<String, Object?> args) {
    final expression = _text(args, 'expression') ?? '';
    const line = 'Adding up';
    if (expression.isEmpty ||
        expression.length > 500 ||
        expression.contains('\n')) {
      return (result: _error('one line, up to 500 characters'), line: line);
    }
    final calculator = engine();
    final results = calculator?.evaluateDocument(expression);
    final value = results == null || results.isEmpty
        ? null
        : results.values.last.text;
    return (
      result: value == null
          ? _error('the calculator could not read that')
          : jsonEncode({'expression': expression, 'value': value}),
      line: line,
    );
  }

  /// [from] to [to] as the person reads it: "1 to 30 November", "28 November
  /// to 3 December", "notes up to 30 November", with the year when it isn't
  /// this one.
  String _span(DateTime? from, DateTime? to) {
    final year = now().year;
    String day(DateTime d, {bool month = true}) =>
        '${d.day}${month ? ' ${_months[d.month - 1]}' : ''}'
        '${month && d.year != year ? ' ${d.year}' : ''}';
    if (from == null) return 'notes up to ${day(to!)}';
    if (to == null) return 'notes from ${day(from)}';
    if (from == to) return day(from);
    final sameMonth = from.year == to.year && from.month == to.month;
    return '${day(from, month: !sameMonth)} to ${day(to)}';
  }

  static const List<String> _months = [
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
  ];

  static String _iso(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';
}

/// How many of [terms], a question's [questionTerms], [text] holds: how the
/// chats' lookup matches a message, and a question its own chat's earlier
/// messages.
int chatMatches(String text, List<String> terms) {
  final words = text.toLowerCase();
  return terms.where(words.contains).length;
}
