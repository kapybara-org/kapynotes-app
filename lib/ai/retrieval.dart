import '../data/note.dart';
import '../data/notes_store.dart';
import 'note_meaning.dart';

/// A note a question read, as it is sent.
class ReadNote {
  const ReadNote({
    required this.id,
    required this.title,
    required this.text,
    required this.edited,
  });

  final String id;
  final String title;
  final String text;
  final DateTime edited;
}

/// What a question read, and how many notes it could have.
class Retrieval {
  const Retrieval({
    required this.notes,
    required this.matching,
    this.partly = const [],
    this.leftOver = 0,
    this.lookedFor,
    this.recent = false,
    this.latestIds = const {},
  });

  /// Whether the question also read the person's recent notes, since it
  /// asked what they have been doing or its matches were weak or none: it
  /// then gets the last week's days and the open tasks too.
  final bool recent;

  /// Which of [notes] are recent notes rather than ones that match. They
  /// go as their words alone, with none of their pictures, videos or files.
  final Set<String> latestIds;

  /// How many of [notes] are recent notes rather than ones that match:
  /// "Read your 8 latest notes", "Read 2 matching notes and your 6 latest".
  int get latest => latestIds.length;

  /// The words a search looked for when no note held them or anything they
  /// mean, empty when the question had none; null when one did.
  final List<String>? lookedFor;

  final List<ReadNote> notes;

  /// The titles of the picked notes read only in part, since all of them
  /// together were more than the model reads.
  final List<String> partly;

  /// How many picked notes were past the most one answer reads.
  final int leftOver;

  /// The notes with at least one of the question's words: "Read 3 of the 7
  /// matching notes". None when nothing was searched, as for the "This note"
  /// chip's note, read on its own.
  final int matching;
}

/// How much a model is sent.
class RetrievalBudget {
  const RetrievalBudget({
    required this.notes,
    required this.chars,
    required this.charsPerNote,
  });

  final int notes;
  final int chars;
  final int charsPerNote;

  /// Kapy AI Cloud's contract, and the person's own accounts, whose models
  /// read at least as much.
  static const RetrievalBudget cloud = RetrievalBudget(
    notes: 12,
    chars: 48000,
    charsPerNote: 12000,
  );

  /// One model's context, shared by every note.
  factory RetrievalBudget.device(int chars) =>
      RetrievalBudget(notes: 12, chars: chars, charsPerNote: chars);

  /// This budget with room kept for [notes] more notes of [chars] in all,
  /// such as the memories that go with a question.
  RetrievalBudget less({required int notes, required int chars}) {
    final left = this.chars - chars < 0 ? 0 : this.chars - chars;
    return RetrievalBudget(
      notes: this.notes - notes < 1 ? 1 : this.notes - notes,
      chars: left,
      charsPerNote: charsPerNote < left ? charsPerNote : left,
    );
  }
}

/// What a chat about a period reads instead of every note: the period's
/// notes, voice notes and tasks, gathered on the device as a recap of it
/// gathers them, and the recap itself once it is made.
class RetrievalScope {
  const RetrievalScope({
    required this.notes,
    required this.total,
    this.overview,
  });

  /// The period's visible notes and voice notes, each with its note's id,
  /// and its tasks as one note with none.
  final List<ReadNote> notes;

  /// How many notes the period holds: "Read 3 of the 14 notes".
  final int total;

  /// The period's recap, read first whatever the question, as one of the
  /// notes.
  final ReadNote? overview;
}

/// A note shorter than this is not worth reading once the budget is nearly
/// spent: a few lines from the middle of the twelfth note mislead more than
/// they inform.
const int _minimumUsefulChars = 400;

/// The longest title the cloud contract takes.
const int _maxTitleChars = 200;

/// The notes a question should read, best first, never a hidden one.
///
/// A question is not a search query: "what did I plan for the trip to
/// Lisbon?" holds two words worth looking for. So it is split the way the
/// notes list splits a search ([noteSearchTerms]), the words that carry no
/// meaning are dropped, and each note is scored by how many of the rest it
/// holds in the same text the list searches ([Note.searchText]), a word in
/// the title counting three times. "Today", "yesterday" and "this week" are
/// read as when a note was edited rather than as words in it, so "summarise
/// what I wrote yesterday" finds yesterday's notes. Recency breaks ties.
///
/// [mediaWords] adds what a note's pictures, videos and files are known by
/// (lib/ai/note_media.dart), so "the whiteboard photo" finds the note that
/// holds one, and a file's words find its note.
///
/// [results] gives what the calculator shows beside each line of a note, so
/// "what's my total?" reads the total the note shows. Worked out only for
/// the notes that are read.
///
/// [noteId] is the "This note" chip: the question is about that note, so it
/// is read on its own whatever the question's words, and nothing is read
/// when it is hidden or deleted.
///
/// With [scope], the question reads the period's material alone, ranked the
/// same way against it, the recap first. A period is when, so the question's
/// time words weigh nothing. When none of its words are in the period, every
/// note of it is as good as another, and the latest are read first.
///
/// With [everything], nothing tagged means all the person's notes: a
/// question about what they have been doing lately ([asksAboutLately])
/// reads the last week's notes first, and one whose words no note holds
/// reads their latest notes rather than nothing, still saying what it
/// looked for. Without it, as for the person's own coding apps, only the
/// notes that match are read.
Retrieval retrieve({
  required NotesStore store,
  required String question,
  required RetrievalBudget budget,
  String? noteId,
  String? onScreen,
  List<String> mentioned = const [],
  RetrievalScope? scope,
  String Function(Note note)? mediaWords,
  Map<int, String> Function(Note note)? results,
  bool hidden = false,
  bool everything = false,
}) {
  final lately = everything && asksAboutLately(question);
  final terms = questionTerms(
    lately ? question.replaceAll(_lately, ' ') : question,
  );
  String extra(Note? note) =>
      note == null || mediaWords == null ? '' : '\n${mediaWords(note)}';
  if (scope != null) {
    return _withinScope(store, scope, terms, budget, extra);
  }
  if (mentioned.isNotEmpty) {
    return _picked(store, [?noteId, ...mentioned], budget, results);
  }
  if (noteId != null) {
    final chip = _visible(store, noteId);
    return Retrieval(
      notes: chip == null ? const [] : _fit([_asRead(chip, results)], budget),
      matching: 0,
    );
  }
  final now = store.now();
  final window = _editedWithin(question, now);
  final meanings = [for (final term in terms) _Meaning(term)];
  final scored = <({ReadNote note, int score})>[];
  final sources = <ReadNote, Note>{};
  var held = 0;
  final notes = [
    for (final note in [
      ...store.notes,
      ...store.archivedNotes,
      if (hidden) ...store.hiddenNotes,
    ])
      if (!note.isHidden || hidden) note,
  ];
  for (final note in notes) {
    var (:score, :covered) = _score(
      note.title,
      note.searchText + extra(note),
      terms,
      meanings: meanings,
      id: note.id,
    );
    if (window != null &&
        !note.updatedAt.isBefore(window.from) &&
        note.updatedAt.isBefore(window.to)) {
      score += 2;
    }
    if (score == 0) continue;
    if (covered > held) held = covered;
    if (now.difference(note.updatedAt) < _recently) score += 1;
    if (note.id == onScreen) score += _onScreenHint;
    final read = _asRead(note);
    sources[read] = note;
    scored.add((note: read, score: score));
  }
  if (_stemsOf.length > 2 * notes.length) {
    final ids = {for (final note in notes) note.id};
    _stemsOf.removeWhere((key, _) => !ids.contains(key.split('\t').first));
  }
  _rank(scored);
  final matched = [for (final entry in scored) entry.note];
  final weak =
      everything &&
      (matched.isEmpty || (window == null && held * 2 < terms.length));
  final recent = <ReadNote>[];
  if (lately || weak) {
    final ids = {for (final note in matched) note.id};
    final newest = [
      for (final note in notes)
        if (!ids.contains(note.id)) note,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final days = _lastDays(now, _latelyDays);
    final lastWeek = [
      for (final note in newest)
        if (!note.updatedAt.isBefore(days.from)) note,
    ];
    for (final note
        in (lastWeek.isEmpty && matched.isEmpty ? newest : lastWeek).take(
          _recentNotes,
        )) {
      final read = _asRead(note);
      sources[read] = note;
      recent.add(read);
    }
  }
  final ranked = [...matched, ...recent];
  final read = _fit(
    results == null
        ? ranked
        : ranked.map((read) => _asRead(sources[read]!, results)),
    budget,
  );
  final recentIds = {for (final note in recent) note.id};
  return Retrieval(
    notes: read,
    matching: matched.length,
    lookedFor: matched.isEmpty ? terms : null,
    recent: lately || weak,
    latestIds: {
      for (final note in read)
        if (recentIds.contains(note.id)) note.id,
    },
  );
}

/// The most recent notes a question adds to what matches it: enough for
/// a week's days, and no more, since each one goes to the model.
const int _recentNotes = 8;

/// How far back "lately" reaches: the last week, today included.
const int _latelyDays = 7;

/// Whether [question] asks what the person has been doing lately, or what
/// is on now, in words that name no note: "what am I up to?", "catch me
/// up", "what's going on this week?", "kya chal raha hai?".
bool asksAboutLately(String question) => _lately.hasMatch(question);

final RegExp _lately = RegExp(
  r"(?<![\p{L}\p{N}])("
  r"up ?to|been (doing|up|working on)|working on|busy with|going on|"
  r"happening|on my (plate|mind|list)|catch me up|catch up|recap|agenda|"
  r"lately|recently|these days|my (day|week)|what('s| is) on|"
  r"what('s| is) next|focus on|priorities|"
  r"kya (chal|kar|ho) (raha|rahi|rahe)|aaj ?kal|आजकल|क्या चल रहा"
  r")(?![\p{L}\p{N}])",
  caseSensitive: false,
  unicode: true,
);

({DateTime from, DateTime to}) _lastDays(DateTime now, int days) {
  final today = DateTime(now.year, now.month, now.day);
  return (
    from: today.subtract(Duration(days: days - 1)),
    to: today.add(const Duration(days: 1)),
  );
}

/// The note on screen, when it matches, counts as much as a word in its
/// title: a question asked beside a note is most likely about it. With its
/// chip taken off, it is never read only for being on screen.
const int _onScreenHint = 3;

/// A note that matches and was edited this recently ranks above one as good
/// that was not.
const Duration _recently = Duration(days: 3);

/// A question's word, and what else it finds: its other forms, and the
/// words its topic or place links it to.
class _Meaning {
  _Meaning(String term)
    : stem = wordStem(term),
      related = relatedWords(term),
      money = asksAboutMoney(term);

  final String stem;
  final Set<String> related;
  final bool money;
}

Retrieval _withinScope(
  NotesStore store,
  RetrievalScope scope,
  List<String> terms,
  RetrievalBudget budget,
  String Function(Note? note) extra,
) {
  final scored = <({ReadNote note, int score})>[
    for (final note in scope.notes)
      if (note.id.isEmpty ? null : _visible(store, note.id) case final held
          when note.id.isEmpty || held != null)
        (
          note: note,
          score: _score(note.title, note.text + extra(held), terms).score,
        ),
  ];
  final matched = [
    for (final entry in scored)
      if (entry.score > 0) entry,
  ];
  final ranked = matched.isEmpty ? scored : matched;
  _rank(ranked);
  final notes = {
    for (final entry in ranked)
      if (entry.note.id.isNotEmpty) entry.note.id,
  };
  return Retrieval(
    notes: _fit([
      ?scope.overview,
      for (final entry in ranked) entry.note,
    ], budget),
    matching: matched.isEmpty ? scope.total : notes.length,
  );
}

/// The notes picked for a question, the chip's first, each read in full
/// when they all fit and otherwise each given an even share of the room,
/// the first part of a long one read. None is dropped without a word: past
/// the most one answer reads, [Retrieval.leftOver] counts them.
Retrieval _picked(
  NotesStore store,
  List<String> ids,
  RetrievalBudget budget, [
  Map<int, String> Function(Note note)? results,
]) {
  final notes = <Note>[];
  for (final id in {...ids}) {
    if (_visible(store, id) case final note?) notes.add(note);
  }
  final read = [
    for (final note in notes.take(budget.notes)) _asRead(note, results),
  ];
  final room = [for (final note in read) note.text.length];
  var left = budget.chars;
  var open = [for (var i = 0; i < read.length; i++) i];
  final share = List.filled(read.length, 0);
  while (open.isNotEmpty) {
    final even = left ~/ open.length;
    if (even == 0) break;
    final still = <int>[];
    for (final i in open) {
      final want = room[i] - share[i];
      final cap = budget.charsPerNote - share[i];
      final give = [want, even, cap].reduce((a, b) => a < b ? a : b);
      share[i] += give;
      left -= give;
      if (share[i] < room[i] && share[i] < budget.charsPerNote) still.add(i);
    }
    open = still;
  }
  final partly = <String>[];
  final fitted = <ReadNote>[];
  for (final (i, note) in read.indexed) {
    final cut = share[i] < note.text.length;
    if (cut) partly.add(note.title);
    fitted.add(
      ReadNote(
        id: note.id,
        title: note.title.length > _maxTitleChars
            ? note.title.substring(0, _maxTitleChars)
            : note.title,
        text: cut ? note.text.substring(0, share[i]) : note.text,
        edited: note.edited,
      ),
    );
  }
  return Retrieval(
    notes: fitted,
    matching: 0,
    partly: partly,
    leftOver: notes.length - read.length,
  );
}

/// Best first, the latest first among equals.
void _rank(List<({ReadNote note, int score})> scored) => scored.sort((a, b) {
  final byScore = b.score.compareTo(a.score);
  return byScore != 0 ? byScore : b.note.edited.compareTo(a.note.edited);
});

ReadNote _asRead(Note note, [Map<int, String> Function(Note note)? results]) =>
    ReadNote(
      id: note.id,
      title: note.title,
      text: results == null ? note.searchText : note.readText(results(note)),
      edited: note.updatedAt,
    );

/// [ranked], from the first, as many as [budget] takes, each cut to the room
/// left. Read lazily, so a note past the budget is never made.
List<ReadNote> _fit(Iterable<ReadNote> ranked, RetrievalBudget budget) {
  final read = <ReadNote>[];
  var spent = 0;
  final next = ranked.iterator;
  while (read.length < budget.notes &&
      budget.chars - spent >= _minimumUsefulChars &&
      next.moveNext()) {
    final note = next.current;
    final room = budget.chars - spent;
    var text = note.text;
    final cap = room < budget.charsPerNote ? room : budget.charsPerNote;
    if (text.length > cap) text = text.substring(0, cap);
    spent += text.length;
    read.add(
      ReadNote(
        id: note.id,
        title: note.title.length > _maxTitleChars
            ? note.title.substring(0, _maxTitleChars)
            : note.title,
        text: text,
        edited: note.edited,
      ),
    );
  }
  return read;
}

/// The notes in [notes] that are still there and still not hidden, or with
/// [hidden], while Hidden Notes is open, not deleted.
///
/// Run on the way out, after everything else: a note hidden while the model
/// was being chosen, or a path that forgot to filter, still never leaves.
List<ReadNote> readableNotes(
  NotesStore store,
  List<ReadNote> notes, {
  bool hidden = false,
}) => [
  for (final note in notes)
    if (_visible(store, note.id, hidden: hidden) != null) note,
];

Note? _visible(NotesStore store, String id, {bool hidden = false}) {
  for (final note in store.allNotes) {
    if (note.id == id) {
      return (note.isHidden && !hidden) || note.isTrashed ? null : note;
    }
  }
  return null;
}

/// The words of [question] worth looking for: the notes list's terms, with
/// punctuation trimmed off their ends and English stop words dropped, and
/// the words [_editedWithin] reads as a time.
List<String> questionTerms(String question) {
  final terms = <String>[];
  for (final raw in noteSearchTerms(question)) {
    final term = raw.replaceAll(_edges, '').replaceFirst(_possessive, '');
    if (term.length < 2 ||
        _stopWords.contains(term) ||
        _timeWords.contains(term)) {
      continue;
    }
    if (!terms.contains(term)) terms.add(term);
  }
  return terms;
}

/// The days a question names, as a span of edit times.
({DateTime from, DateTime to})? _editedWithin(String question, DateTime now) {
  final words = question.toLowerCase();
  final today = DateTime(now.year, now.month, now.day);
  if (words.contains('yesterday')) {
    return (from: today.subtract(const Duration(days: 1)), to: today);
  }
  if (words.contains('today')) {
    return (from: today, to: today.add(const Duration(days: 1)));
  }
  if (words.contains('week')) {
    return (
      from: today.subtract(const Duration(days: 6)),
      to: today.add(const Duration(days: 1)),
    );
  }
  return null;
}

const Set<String> _timeWords = {'today', 'yesterday', 'week'};

/// A word in the title counts three, in the text one. With [meanings], a
/// word's other forms count the same, and a word it is linked to (a topic's,
/// a place's, an amount for a question of money) two in the title and one in
/// the text, once for each of the question's words. [covered] is how many of
/// the words the note holds in any of these ways.
({int score, int covered}) _score(
  String heading,
  String text,
  List<String> terms, {
  List<_Meaning> meanings = const [],
  String id = '',
}) {
  if (terms.isEmpty) return (score: 0, covered: 0);
  final title = heading.toLowerCase();
  final lines = [
    for (final line in text.split('\n'))
      line.toLowerCase().replaceAll(_whitespace, ' '),
  ];
  late final titleWords = _stems('$id\ttitle', title);
  late final textWords = _stems('$id\ttext', lines.join(' '));
  var score = 0;
  var covered = 0;
  for (final (i, term) in terms.indexed) {
    final meaning = i < meanings.length ? meanings[i] : null;
    final before = score;
    if (title.contains(term) ||
        (meaning != null && titleWords.contains(meaning.stem))) {
      score += 3;
    } else if (lines.any((line) => line.contains(term)) ||
        (meaning != null && textWords.contains(meaning.stem))) {
      score += 1;
    } else if (meaning == null) {
      continue;
    } else if (meaning.related.any(titleWords.contains)) {
      score += 2;
    } else if (meaning.related.any(textWords.contains) ||
        (meaning.money &&
            moneySigns.any((sign) => lines.any((l) => l.contains(sign))))) {
      score += 1;
    }
    if (score > before) covered++;
  }
  return (score: score, covered: covered);
}

/// The stems of [text]'s words, kept for each note's title and text
/// between questions, since notes rarely change between two of them.
Set<String> _stems(String key, String text) {
  final kept = _stemsOf[key];
  if (kept != null && kept.text == text) return kept.stems;
  final stems = {
    for (final match in _word.allMatches(text)) wordStem(match[0]!),
  };
  _stemsOf[key] = (text: text, stems: stems);
  return stems;
}

final Map<String, ({String text, Set<String> stems})> _stemsOf = {};

final RegExp _word = RegExp(r"[\p{L}\p{N}]+", unicode: true);

final RegExp _edges = RegExp(r"^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$", unicode: true);
final RegExp _possessive = RegExp(r"['’]s$");
final RegExp _whitespace = RegExp(r'\s+');

/// English words that say nothing about which note is meant, the words a
/// question to a notes app is made of ("find", "notes", "summarise"), and
/// Hinglish's own ("kya", "hai", "raha").
final Set<String> _stopWords =
    ('about above after again all also am an and any are as at be '
            'because been before being below between both but by can could did '
            'do does doing done down during each either else ever every few '
            'find for from further get give got had has have having he her here '
            'hers him his how if in into is it its just know let like list me '
            'mine more most my myself no nor not note notes now of off on once '
            'only or other our ours out over own please same say said she '
            'should show so some such tell than that the their theirs them then '
            'there these they thing things this those through to too under '
            'until up us very was we were what when where which while who whom '
            'why will with would wrote write written you your yours anything '
            'something summarise summarize summary still yet already '
            'hai hain kya ka ki ke ko mein se aur bhi toh tha thi raha rahi '
            'rahe hoon hun kuch mera meri mere')
        .split(' ')
        .toSet();
