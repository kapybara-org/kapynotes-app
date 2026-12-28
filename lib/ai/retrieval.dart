import '../data/note.dart';
import '../data/notes_store.dart';
import 'asked_span.dart';
import 'note_meaning.dart';

/// A note a question read, as it is sent.
class ReadNote {
  const ReadNote({
    required this.id,
    required this.title,
    required this.text,
    required this.edited,
    this.parts = const [],
    this.listed = const [],
  });

  final String id;
  final String title;
  final String text;
  final DateTime edited;

  /// The person's notes this one holds in full, when several short notes
  /// from the days a question asks about go together as one, since a
  /// question reads at most [RetrievalBudget.notes].
  final List<ReadNote> parts;

  /// The notes this one names by their day and title only: the list of a
  /// stretch of days' notes when they are more than one answer reads.
  final List<String> listed;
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
    this.about,
    this.span,
    this.byTitle = 0,
  });

  /// The note the question is about, read first: the open note when the
  /// question points at it ("this", "here", "summarise") or holds its words,
  /// or the note a change goes to. Null when it is about none in particular.
  final String? about;

  /// The days the question asks about, whose notes it read.
  final AskedSpan? span;

  /// How many of [span]'s notes were more than one answer reads, so they
  /// went by their day and title alone.
  final int byTitle;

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
  /// matching notes". None when nothing was searched, as for a note asked
  /// about on its own.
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
/// [onScreen] is the note open beside the question. Nothing is tagged for
/// it: it is read first when the question points at it ([pointsAtOpenNote])
/// or holds its words, and when [change] asks for a change that names no
/// other note ([namedNotes]), which then goes to it. Otherwise it is one
/// note among all, ahead of an equal match, and never read only for being
/// open.
///
/// [span] is the days the question asks about ([askedSpan]): their notes
/// are read, found by the day each sits on ([dayOf]) and by when it was
/// written or changed, all of them when they fit and otherwise the fullest
/// whole with a list of every one by day and title ([Retrieval.byTitle]).
///
/// [mentioned] are the notes the person picked with @, Add or a drag: they
/// are read on their own, as they are what the question is about.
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
/// notes that match are read. Without [withLatest], as for Kapy AI Cloud
/// when it looks things up itself, the latest notes are left for it to ask
/// for, and [Retrieval.recent] still says they would have gone.
Retrieval retrieve({
  required NotesStore store,
  required String question,
  required RetrievalBudget budget,
  String? onScreen,
  bool change = false,
  AskedSpan? span,
  DateTime Function(Note note)? dayOf,
  List<String> mentioned = const [],
  RetrievalScope? scope,
  String Function(Note note)? mediaWords,
  Map<int, String> Function(Note note)? results,
  bool hidden = false,
  bool everything = false,
  bool withLatest = true,
}) {
  final lately = everything && asksAboutLately(question);
  final asked = span == null ? question : withoutDayWords(question);
  final terms = questionTerms(lately ? asked.replaceAll(_lately, ' ') : asked);
  String extra(Note? note) =>
      note == null || mediaWords == null ? '' : '\n${mediaWords(note)}';
  if (scope != null) {
    return _withinScope(store, scope, terms, budget, extra);
  }
  final open = onScreen == null
      ? null
      : _visible(store, onScreen, hidden: hidden);
  final notes = [
    for (final note in [
      ...store.notes,
      ...store.archivedNotes,
      if (hidden) ...store.hiddenNotes,
    ])
      if (!note.isHidden || hidden) note,
  ];
  // Asked about the open note while it can't be read, it reads nothing
  // rather than other notes in its place.
  if (onScreen != null && open == null && pointsAtOpenNote(question)) {
    return const Retrieval(notes: [], matching: 0);
  }
  final points =
      open != null &&
      (pointsAtOpenNote(question) ||
          (span == null && _asksOfANote(question, terms)) ||
          (terms.isNotEmpty &&
              _score(
                    open.title,
                    open.searchText + extra(open),
                    terms,
                    meanings: [for (final term in terms) _Meaning(term)],
                    id: open.id,
                  ).covered ==
                  terms.length));
  final named = change ? namedNotes(question, notes) : const <Note>[];
  final target = !change
      ? null
      : open != null && (_inThisNote.hasMatch(question) || named.isEmpty)
      ? open
      : named.length == 1
      ? named.single
      : open;
  if (mentioned.isNotEmpty) {
    // A change goes to the pick its words name, the open note when they say
    // so, or the one note picked.
    final picks = {...mentioned};
    final about = !change
        ? (points ? open.id : null)
        : [
                for (final note in named)
                  if (picks.contains(note.id)) note.id,
              ].singleOrNull ??
              (open != null && _inThisNote.hasMatch(question)
                  ? open.id
                  : picks.length == 1
                  ? picks.single
                  : open?.id);
    final picked = _picked(
      store,
      [
        if (points || (about != null && about == open?.id)) ?open?.id,
        ...mentioned,
      ],
      budget,
      results,
    );
    final ids = {for (final note in picked.notes) note.id};
    return Retrieval(
      notes: picked.notes,
      matching: 0,
      partly: picked.partly,
      leftOver: picked.leftOver,
      about: ids.contains(about) ? about : null,
    );
  }
  final focus = [?target, if (points && open != target) open];
  if (span != null) {
    return _inSpan(
      notes,
      span,
      terms,
      budget,
      first: focus,
      dayOf: dayOf ?? (note) => note.updatedAt,
      results: results,
      extra: extra,
    );
  }
  if (focus.isNotEmpty) {
    // What a change is to write, in quotes, is no name to look for.
    final beyond = _beyond(
      focus,
      notes,
      change ? questionTerms(asked.replaceAll(_quoted, ' ')) : terms,
      extra,
    );
    final fitted = _fit([
      for (final note in [...focus, ...beyond]) _asRead(note, results),
    ], budget);
    return Retrieval(
      notes: fitted,
      matching: 0,
      about: fitted.isEmpty ? null : focus.first.id,
    );
  }
  final now = store.now();
  final window = _editedWithin(question, now);
  final meanings = [for (final term in terms) _Meaning(term)];
  final scored = <({ReadNote note, int score})>[];
  final sources = <ReadNote, Note>{};
  var held = 0;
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
    if (note.id == open?.id) {
      score += covered * 2 >= terms.length ? _openHolds : _onScreenHint;
    }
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
  if ((lately || weak) && withLatest) {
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
  final fitted = _fit(
    results == null
        ? ranked
        : ranked.map((read) => _asRead(sources[read]!, results)),
    budget,
  );
  final recentIds = {for (final note in recent) note.id};
  final first = fitted.firstOrNull?.id;
  return Retrieval(
    notes: fitted,
    matching: matched.length,
    lookedFor: matched.isEmpty ? terms : null,
    recent: lately || weak,
    latestIds: {
      for (final note in fitted)
        if (recentIds.contains(note.id)) note.id,
    },
    about:
        scored.isNotEmpty &&
            first == open?.id &&
            scored.first.score >= _openHolds
        ? first
        : null,
  );
}

/// Whether [question] points at the note open beside it: "this", "here",
/// "it", "this note", "isme", "यह", rather than at a week or a month ("this
/// week", "is mahine").
bool pointsAtOpenNote(String question) => _pointing.hasMatch(
  question.toLowerCase().replaceAll(_thisTime, ' ').replaceAll(_isTime, ' '),
);

final RegExp _pointing = RegExp(
  r"(?<![\p{L}\p{M}\p{N}])("
  r"this|these|here|it|its|above|the note|current note|open note|"
  r"isme|ismein|isse|isko|iska|iski|iske|yeh|ye|yahan|is (note|page|list|plan)|"
  r"इसमें|इसमे|इसे|इसको|इसका|इसकी|इसके|यह|ये|यहाँ|यहां|इस (नोट|पेज|लिस्ट)"
  r")(?![\p{L}\p{M}\p{N}])",
  caseSensitive: false,
  unicode: true,
);

/// "This" naming a time, not the note.
final RegExp _thisTime = RegExp(
  r"\bthis (week|weekend|month|year|morning|afternoon|evening|time|quarter|"
  r"monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b|\bis it\b(?= (today|tomorrow|time))",
);

/// Hindi's "is" naming a time.
final RegExp _isTime = RegExp(
  r"(?<![\p{L}\p{M}\p{N}])(is|iss|इस) (haft[ae]|mahine|mahina|saal|sal|week|month|year|हफ़्ते|हफ्ते|महीने|साल)",
  unicode: true,
);

/// Phrases that put a change in the open note even when another note's
/// title is in the question: "add these ideas to this note", "isme jod do".
final RegExp _inThisNote = RegExp(
  r"(?<![\p{L}\p{M}\p{N}])("
  r"this note|this page|this list|here|in this|to this|into this|of this|"
  r"isme|ismein|is note|इसमें|इसमे|इस नोट"
  r")(?![\p{L}\p{M}\p{N}])",
  caseSensitive: false,
  unicode: true,
);

/// Whether [question] asks for something done to a note and names nothing
/// else: "summarise", "translate to Hindi", "make tasks", "fix the
/// spelling", so it is about the open one.
bool _asksOfANote(String question, List<String> terms) =>
    _noteVerbs.hasMatch(question) &&
    terms.every((term) => _askWords.contains(term));

final RegExp _noteVerbs = RegExp(
  r"(?<![\p{L}\p{M}\p{N}])("
  r"summari[sz]e|sum (it )?up|tl;?dr|translate|proofread|shorten|"
  r"make (it )?(shorter|longer|clearer|simpler|formal|casual)|rewrite|"
  r"reword|simplify|explain|fix (the )?(spelling|grammar|typos?)|"
  r"clean (it )?up|format|turn .{0,20}into|make tasks|key points|"
  r"action items|next steps|tasks"
  r")(?![\p{L}\p{M}\p{N}])",
  caseSensitive: false,
  unicode: true,
);

/// Words that say what to do with a note rather than which one: dropped
/// when looking past the open note for another.
const Set<String> _askWords = {
  'summarise',
  'summarize',
  'sum',
  'tl;dr',
  'tldr',
  'translate',
  'proofread',
  'shorten',
  'shorter',
  'longer',
  'clearer',
  'simpler',
  'formal',
  'casual',
  'make',
  'rewrite',
  'reword',
  'simplify',
  'explain',
  'fix',
  'spelling',
  'grammar',
  'typo',
  'typos',
  'clean',
  'format',
  'turn',
  'into',
  'list',
  'checklist',
  'table',
  'bullets',
  'bullet',
  'points',
  'key',
  'tasks',
  'task',
  'action',
  'items',
  'next',
  'steps',
  'add',
  'remove',
  'delete',
  'change',
  'put',
  'move',
  'hindi',
  'english',
  'marathi',
  'tamil',
  'spanish',
  'french',
  'german',
  'open',
  'say',
  'says',
  'mean',
  'means',
  'mention',
  'mentions',
  'line',
  'lines',
  'words',
  'word',
  'paragraph',
  'title',
  'heading',
  'top',
  'bottom',
  'end',
  'start',
  'realistic',
  'good',
  'right',
  'correct',
  'wrong',
  'missing',
  'better',
  'jod',
  'likh',
  'bana',
  'karo',
  'kar',
  'do',
  'dena',
  'hata',
  'badal',
  'plan',
};

/// The notes [question] names by their title, other than by @: "add milk to
/// the grocery list" names "Grocery list". Words in quotes are what to
/// write, never a name. A title counts only where the words point at it as
/// a note: after "to", "in" or "into" ("add it to Tasks", "grocery list
/// mein"), or as "the … note" or "my … list". "Add a task to call Priya"
/// names no note called Tasks. Among notes of the same title the latest
/// counts, and of two titles the longer one, so "home repairs" beats
/// "Home"; none when two of the same length are named.
List<Note> namedNotes(String question, List<Note> notes) {
  final unquoted = question.replaceAll(_quoted, ' ');
  final words = {for (final term in questionTerms(unquoted)) wordStem(term)};
  if (words.isEmpty) return const [];
  final said = _wordStems(unquoted);
  final byTitle = <String, Note>{};
  for (final note in notes) {
    final title = [
      for (final term in questionTerms(note.title))
        if (term.length >= 3) wordStem(term),
    ];
    if (title.isEmpty || !title.every(words.contains)) continue;
    if (!_pointsAtTitle(said, _wordStems(note.title))) continue;
    final key = title.join(' ');
    final kept = byTitle[key];
    if (kept == null || note.updatedAt.isAfter(kept.updatedAt)) {
      byTitle[key] = note;
    }
  }
  if (byTitle.isEmpty) return const [];
  final longest = byTitle.keys
      .map((key) => key.split(' ').length)
      .reduce((a, b) => a > b ? a : b);
  return [
    for (final MapEntry(:key, :value) in byTitle.entries)
      if (key.split(' ').length == longest) value,
  ];
}

final RegExp _quoted = RegExp(r"""'[^']*'|"[^"]*"|“[^”]*”|‘[^’]*’""");

/// Every word of [text], lowercased and stemmed, in order, with
/// [_clauseEnd] where a stop, comma or the like ends a clause.
List<String> _wordStems(String text) => [
  for (final match in _wordRun.allMatches(text.toLowerCase()))
    match[1] != null ? _clauseEnd : wordStem(match[0]!),
];

final RegExp _wordRun = RegExp(
  r'[\p{L}\p{M}\p{N}]+|([,.;:!?\u0964\n]+)',
  unicode: true,
);

const _clauseEnd = '|';

/// Whether [said] has [title] where it points at a note: after a word that
/// puts something in it, as "the … note" or "my … list", or before "mein".
///
/// A bare "to Tasks" points only where the title ends the clause ("add it to
/// Tasks", "put this in Links."), as "to plan the offsite" is a verb. "to
/// the gym" after an earlier "to go" is where to go, not where to write.
bool _pointsAtTitle(List<String> said, List<String> title) {
  if (title.isEmpty || title.length > said.length) return false;
  for (var at = 0; at + title.length <= said.length; at++) {
    var same = true;
    for (var i = 0; i < title.length && same; i++) {
      same = said[at + i] == title[i];
    }
    if (!same) continue;
    var before = at - 1;
    final owned = before >= 0 && _owners.contains(said[before]);
    if (owned) before--;
    final after = at + title.length;
    final next = after < said.length ? said[after] : null;
    final ends = next == null || next == _clauseEnd || _andSo.contains(next);
    final kind = next != null && _noteKinds.contains(next);
    if (before >= 0 && _into.contains(said[before])) {
      if (owned ? !_afterAVerb(said, before) : ends || kind) return true;
    }
    if (owned && kind) return true;
    if (next != null && _inHindi.contains(next)) return true;
  }
  return false;
}

/// Whether a bare "to" and a word that is no note's owner come before
/// [at] in its clause: "add a note to go to the gym".
bool _afterAVerb(List<String> said, int at) {
  for (var i = at - 1; i >= 0 && said[i] != _clauseEnd; i--) {
    if (said[i] == 'to' && !_owners.contains(said[i + 1])) return true;
  }
  return false;
}

final Set<String> _andSo = {'and', 'too', 'also', 'please', 'pls'};

const _owners = {'the', 'my', 'our'};
final Set<String> _into = {
  for (final word in ['to', 'in', 'into', 'onto', 'inside', 'under', 'on'])
    wordStem(word),
};
final Set<String> _noteKinds = {
  for (final word in ['note', 'notes', 'list', 'page', 'doc', 'file'])
    wordStem(word),
};
final Set<String> _inHindi = {
  for (final word in ['mein', 'me', 'mai', 'में', 'par', 'pe', 'पर'])
    wordStem(word),
};

/// The notes past [focus] that [terms] reach: ones that hold, in the title
/// or all together, the question's words [focus] does not, once the words
/// that only say what to do are dropped. "Compare this with the Q3 plan"
/// reads the Q3 plan too; "summarise this" nothing more.
List<Note> _beyond(
  List<Note> focus,
  List<Note> notes,
  List<String> terms,
  String Function(Note? note) extra,
) {
  final left = [
    for (final term in terms)
      if (!_askWords.contains(term) &&
          !focus.any(
            (note) => _score(note.title, note.searchText, [term]).score > 0,
          ))
        term,
  ];
  if (left.isEmpty) return const [];
  final ids = {for (final note in focus) note.id};
  final scored = <({Note note, int score})>[];
  for (final note in notes) {
    if (ids.contains(note.id)) continue;
    final (:score, :covered) = _score(
      note.title,
      note.searchText + extra(note),
      left,
      id: note.id,
    );
    final inTitle = score >= 3;
    if (score == 0 ||
        (!inTitle && (covered < left.length || left.length < 2))) {
      continue;
    }
    scored.add((note: note, score: score));
  }
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0
        ? byScore
        : b.note.updatedAt.compareTo(a.note.updatedAt);
  });
  return [for (final entry in scored.take(_beyondNotes)) entry.note];
}

/// The most notes read past the one a question is about.
const int _beyondNotes = 6;

/// A stretch of days' notes: [first], then every note that sits on one of
/// [span]'s days or was written or changed in it, each whole and in the
/// order of their days, and after them the notes outside it that hold the
/// question's words in their title, so "what do I run on Thursdays?" still
/// reads the running plan.
///
/// More notes than one answer reads go several to one, each with its day
/// and title. When they are more than its words, every note is listed by
/// day and title, and the fullest (those the question's words find first)
/// go whole while they fit.
Retrieval _inSpan(
  List<Note> notes,
  AskedSpan span,
  List<String> terms,
  RetrievalBudget budget, {
  required List<Note> first,
  required DateTime Function(Note note) dayOf,
  required Map<int, String> Function(Note note)? results,
  required String Function(Note? note) extra,
}) {
  final ids = {for (final note in first) note.id};
  final days = <String, DateTime>{};
  final inSpan = <Note>[];
  for (final note in notes) {
    final day = dayOf(note);
    if (!span.holds(day) &&
        !span.holds(note.createdAt) &&
        !span.holds(note.updatedAt)) {
      continue;
    }
    days[note.id] = span.holds(day)
        ? day
        : span.holds(note.updatedAt)
        ? note.updatedAt
        : note.createdAt;
    if (!ids.contains(note.id)) inSpan.add(note);
  }
  final total =
      inSpan.length + first.where((n) => days.containsKey(n.id)).length;
  int byDay(Note a, Note b) {
    final order = days[a.id]!.compareTo(days[b.id]!);
    return order != 0 ? order : a.updatedAt.compareTo(b.updatedAt);
  }

  ReadNote whole(Note note) => _asRead(note, results);
  final opening = _fit([for (final note in first) whole(note)], budget);
  var room =
      budget.chars -
      opening.fold<int>(0, (sum, note) => sum + note.text.length);
  var slots = budget.notes - opening.length;
  final texts = {for (final note in inSpan) note.id: whole(note)};
  int size(Note note) {
    final length = texts[note.id]!.text.length;
    return length < budget.charsPerNote ? length : budget.charsPerNote;
  }

  // What a note takes read with others: its words, its day and title.
  int cost(Note note) => size(note) + _partHeading(note, days).length + 2;
  final all = inSpan.fold(0, (sum, note) => sum + cost(note));
  final out = <ReadNote>[...opening];
  var byTitle = 0;
  var chosen = inSpan;
  if (inSpan.isNotEmpty && all > room) {
    // Every note by its day and title, then the fullest whole.
    final index = _spanIndex(span, [...inSpan]..sort(byDay), days, budget);
    room -= index.text.replaceAll(_indexMark, _readInFull).length;
    slots -= 1;
    final scores = {
      for (final note in inSpan)
        note.id: _score(note.title, note.searchText + extra(note), terms).score,
    };
    final ranked = [...inSpan]
      ..sort((a, b) {
        final byScore = scores[b.id]!.compareTo(scores[a.id]!);
        return byScore != 0 ? byScore : size(b).compareTo(size(a));
      });
    chosen = [];
    var spent = 0;
    for (final note in ranked) {
      if (spent + cost(note) > room) continue;
      spent += cost(note);
      chosen.add(note);
    }
    byTitle = inSpan.length - chosen.length;
    final read = {for (final note in chosen) note.id};
    out.add(
      ReadNote(
        id: '',
        title: index.title,
        text: index.text.replaceAllMapped(
          _indexMark,
          (match) => read.contains(match[1]) ? _readInFull : '',
        ),
        edited: index.edited,
        listed: index.listed,
      ),
    );
  }
  chosen = [...chosen]..sort(byDay);
  List<ReadNote> together({int less = 0}) => _together(
    chosen,
    texts,
    days,
    span,
    RetrievalBudget(
      notes: slots - (less > 0 ? 1 : 0),
      chars: room - less,
      charsPerNote: budget.charsPerNote,
    ),
    size,
  );
  var read = together();
  // Told that every note of the span is here whole, and how to answer what
  // the person wrote or did then, the model has no reason to read the span
  // again; and a note can be on a day other than the day it was last
  // changed, which its own date would not tell.
  if (byTitle == 0 && chosen.isNotEmpty) {
    final made = [
      ...inSpan,
      ...first.where((note) => days.containsKey(note.id)),
    ].where((note) => span.holds(note.createdAt)).length;
    final complete = _spanDays(
      span,
      chosen,
      days,
      complete: (total: total, made: made),
    );
    final after = complete.text.length <= room ~/ 4
        ? together(less: complete.text.length)
        : const <ReadNote>[];
    final byId = {for (final note in chosen) note.id: note};
    final whole = {
      for (final read in after)
        if (read.parts.isEmpty && read.text == texts[read.id]?.text)
          read.id
        else if (read.parts.isNotEmpty &&
            read.text ==
                [
                  for (final part in read.parts)
                    '${_partHeading(byId[part.id]!, days)}\n${texts[part.id]!.text}',
                ].join('\n\n'))
          for (final part in read.parts) part.id,
    };
    final openingWhole = first
        .where((note) => days.containsKey(note.id))
        .every(
          (note) => opening.any(
            (given) =>
                given.id == note.id &&
                given.text == _asRead(note, results).text,
          ),
        );
    if (openingWhole && chosen.every((note) => whole.contains(note.id))) {
      out.add(complete);
      read = after;
    } else if (slots > chosen.length &&
        chosen.any((note) => !_sameDay(days[note.id]!, note.updatedAt))) {
      final onDays = _spanDays(span, chosen, days);
      if (onDays.text.length <= room ~/ 4) {
        out.add(onDays);
        read = together(less: onDays.text.length);
      }
    }
  }
  out.addAll(read);
  final spanIds = {
    for (final note in out) note.id,
    ...{
      for (final note in out)
        for (final part in note.parts) part.id,
    },
  };
  final past = out.fold(0, (sum, note) => sum + note.text.length);
  if (terms.isNotEmpty && out.length < budget.notes) {
    final outside = [
      for (final note in notes)
        if (!spanIds.contains(note.id) &&
            !days.containsKey(note.id) &&
            _score(note.title, '', terms).score >= 3)
          note,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    out.addAll(
      _fit([
        for (final note in outside.take(3)) whole(note),
      ], budget.less(notes: out.length, chars: past)),
    );
  }
  return Retrieval(
    notes: out,
    matching: total,
    span: span,
    byTitle: byTitle,
    about: opening.isEmpty ? null : opening.first.id,
  );
}

/// The notes of [span] that are all read, by the day each is on; with
/// [complete], how many the span holds, [total] of them [made] in it, each
/// in full, and how to answer what the person wrote or did then.
ReadNote _spanDays(
  AskedSpan span,
  List<Note> notes,
  Map<String, DateTime> days, {
  ({int total, int made})? complete,
}) {
  String counted(int total, int made) {
    final older = total - made;
    final inIt = made == 0 ? null : '$made made in it';
    final before = older == 0
        ? null
        : '$older older ${older == 1 ? 'one' : 'ones'} changed or dated in it';
    return total == 1
        ? 'This is the only note from ${span.label}, '
              '${made == 1 ? 'made in it' : 'an older one changed or dated in it'}. '
              'It is among the notes in full. '
        : 'These are all $total notes from ${span.label}: '
              '${[?inIt, ?before].join(' and ')}. '
              'Each is among the notes in full, in the order of their days. ';
  }

  final lines = <String>[
    if (complete case (:final total, :final made))
      '${counted(total, made)}'
          'Asked what the person wrote, did or what happened then, start with '
          'the one-off events in the daily notes, each with its day: go '
          'through every day in order, so no day\'s event is left out, even '
          'a day with only a daily note. Then the other notes by subject; say '
          'everyday repeats once, and never only list titles. Other questions '
          'about this time are answered as usual. By the day each is on, '
          'which can be other than the day it was last changed:'
    else
      'The notes from ${span.label}, by the day each is on, which can be '
          'other than the day it was last changed:',
  ];
  String? day;
  for (final note in notes) {
    final on = _dayName(days[note.id]!);
    lines.add('${on == day ? '' : '\n$on\n'}- “${_oneLine(note.title)}”');
    day = on;
  }
  return ReadNote(
    id: '',
    title: 'Your notes from ${span.label}',
    text: lines.join('\n'),
    edited: span.to,
    listed: [for (final note in notes) note.id],
  );
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

final RegExp _indexMark = RegExp('\u0000([^\u0000]*)\u0000');

const String _readInFull = ' (read in full)';

/// Every note of [span] by its day and title, each marked with its id for
/// the caller to say which are read in full, up to a third of the words.
ReadNote _spanIndex(
  AskedSpan span,
  List<Note> notes,
  Map<String, DateTime> days,
  RetrievalBudget budget,
) {
  final most = [
    budget.charsPerNote,
    budget.chars ~/ 3,
  ].reduce((a, b) => a < b ? a : b);
  final lines = <String>[
    'Every note from ${span.label}, ${notes.length} in all, by the day each '
        'is on. There are more than one answer reads, so only those marked '
        '"read in full" are among the notes; the rest are here by title only.',
  ];
  var length = lines.first.length;
  String? day;
  final listed = <String>[];
  for (final (i, note) in notes.indexed) {
    final on = _dayName(days[note.id]!);
    final line =
        '${on == day ? '' : '\n$on\n'}- “${_oneLine(note.title)}”\u0000${note.id}\u0000';
    if (length + line.length + 40 > most) {
      lines.add('- and ${notes.length - i} more');
      break;
    }
    day = on;
    length += line.length + 1;
    lines.add(line);
    listed.add(note.id);
  }
  return ReadNote(
    id: '',
    title: 'Your notes from ${span.label}',
    text: lines.join('\n'),
    edited: span.to,
    listed: listed,
  );
}

/// [notes] in order, each on its own while [budget] has a note for each, and
/// otherwise several to one strictly by day, each under its day and title,
/// as read_notes gives them: a long note is set apart only when they can't
/// all fit otherwise.
List<ReadNote> _together(
  List<Note> notes,
  Map<String, ReadNote> texts,
  Map<String, DateTime> days,
  AskedSpan span,
  RetrievalBudget budget,
  int Function(Note note) size,
) {
  final slots = budget.notes;
  if (notes.isEmpty || slots < 1) return const [];
  if (notes.length <= slots) {
    return _fit([for (final note in notes) texts[note.id]!], budget);
  }
  final longest = [...notes]..sort((a, b) => size(b).compareTo(size(a)));
  for (var alone = 0; alone < slots; alone++) {
    final own = {for (final note in longest.take(alone)) note.id};
    final groups = <List<Note>>[];
    var group = <Note>[];
    var length = 0;
    for (final note in notes) {
      if (own.contains(note.id)) continue;
      final more = _partHeading(note, days).length + size(note) + 2;
      if (group.isNotEmpty && length + more > budget.charsPerNote) {
        groups.add(group);
        group = [];
        length = 0;
      }
      group.add(note);
      length += more;
    }
    if (group.isNotEmpty) groups.add(group);
    if (own.length + groups.length > slots) continue;
    var spent = 0;
    final out = <ReadNote>[];
    for (final note in notes) {
      if (own.contains(note.id)) {
        final read = texts[note.id]!;
        out.add(
          ReadNote(
            id: read.id,
            title: read.title,
            text: _cut(read.text, size(note)),
            edited: read.edited,
          ),
        );
        spent += size(note);
      } else if (groups.isNotEmpty && groups.first.first == note) {
        final members = groups.removeAt(0);
        final parts = [for (final part in members) texts[part.id]!];
        final text = [
          for (final part in members)
            '${_partHeading(part, days)}\n${_cut(texts[part.id]!.text, size(part))}',
        ].join('\n\n');
        final room = budget.chars - spent;
        if (room < _minimumUsefulChars) break;
        final cut = _cut(
          text,
          [room, budget.charsPerNote].reduce((a, b) => a < b ? a : b),
        );
        spent += cut.length;
        out.add(
          ReadNote(
            id: '',
            title: '${members.length} notes from ${span.label}',
            text: cut,
            edited: members
                .map((part) => part.updatedAt)
                .reduce((a, b) => a.isAfter(b) ? a : b),
            parts: parts,
          ),
        );
      }
    }
    return out;
  }
  return const [];
}

String _partHeading(Note note, Map<String, DateTime> days) =>
    '“${_oneLine(note.title)}”, ${_dayName(days[note.id]!)}';

String _cut(String text, int most) =>
    text.length <= most ? text : text.substring(0, most);

String _oneLine(String text) {
  final line = text.replaceAll(_whitespace, ' ').trim();
  return line.length > 120 ? '${line.substring(0, 120)}…' : line;
}

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _shortMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _dayName(DateTime day) =>
    '${_weekdayNames[day.weekday - 1]} ${day.day} ${_shortMonths[day.month - 1]} ${day.year}';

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
/// title: a question asked beside a note is most likely about it. It is
/// never read only for being on screen.
const int _onScreenHint = 3;

/// The note on screen holding at least half of the question's words goes
/// first, whatever else matches: the question is about it.
const int _openHolds = 1000;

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

/// The notes picked for a question, each read in full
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
        parts: note.parts,
        listed: note.listed,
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
/// Several notes read as one, or listed by title, go only while every one
/// of them still may.
List<ReadNote> readableNotes(
  NotesStore store,
  List<ReadNote> notes, {
  bool hidden = false,
}) => [
  for (final note in notes)
    if (note.parts.isNotEmpty || note.listed.isNotEmpty
        ? [
            for (final part in note.parts) part.id,
            ...note.listed,
          ].every((id) => _visible(store, id, hidden: hidden) != null)
        : _visible(store, note.id, hidden: hidden) != null)
      note,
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
