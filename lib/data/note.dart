import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../ui/editor/markdown_syntax.dart';

import 'note_attachment.dart';
import 'note_drawing.dart';
import 'note_format.dart';

const Object _keepArchivedAt = Object();
const Object _keepHiddenAt = Object();
const Object _keepTrashedAt = Object();
const Object _keepDrawing = Object();

/// A single note. Its title is derived from [body] rather than stored, so it
/// can never drift out of sync with the text.
class Note {
  final String id;
  final String body;
  final List<NoteFormatRange> formats;

  /// Images anchored to U+FFFC placeholders in [body], ordered by offset.
  ///
  /// Held on the note rather than in a side table because an image is part of
  /// the note's content: it has to move, sync, export and be thrown away with
  /// it, and every one of those paths already carries a [Note].
  final List<NoteAttachmentRef> attachments;

  /// The canvas, when this is a drawing rather than written text; null for a
  /// written note.
  ///
  /// A note is one or the other, chosen while it is still new. A drawing's
  /// [body] is only its title, so a build from before drawings still lists it
  /// by name — and syncs its canvas along untouched, because it lives in the
  /// note's document rather than in this model.
  final NoteDrawing? drawing;

  final DateTime createdAt;
  final DateTime updatedAt;

  /// When the note left the main list, or null while it is active.
  ///
  /// Archiving is content state rather than a tombstone. It therefore travels
  /// with the note, can be synced, and can be cleared to restore the note.
  final DateTime? archivedAt;

  /// When the note entered Hidden Notes, or null while it is not hidden.
  ///
  /// Like [archivedAt], this is content state: it follows the note between the
  /// owner's devices inside the encrypted payload. Access credentials do not
  /// follow it. Each device protects the folder with its own system lock or
  /// PIN.
  final DateTime? hiddenAt;

  /// When the note was moved to Recently deleted, or null while it is not
  /// there. It waits [trashKept] there before it goes for good.
  ///
  /// Content state like [archivedAt], so it follows the note between devices
  /// and Put back can clear it. A build from before the trash knows nothing
  /// of it, so moving a note there also sets [archivedAt] when the note was
  /// not archived, at the same time: such a build then shows it in Archive
  /// rather than among the person's notes. See [NotesStore.trashAll].
  final DateTime? trashedAt;

  /// How long a note waits in Recently deleted.
  static const Duration trashKept = Duration(days: 30);

  /// The [updatedAt] the server has confirmed it holds, or null if this note
  /// has never been pushed.
  ///
  /// Storing the confirmed timestamp rather than a boolean flag is what makes
  /// a push safe to interleave with typing: if the user edits while a push is
  /// in flight, [updatedAt] moves on, no longer matches what came back, and
  /// the note simply stays dirty. A flag cleared on success would have thrown
  /// that edit away.
  final DateTime? syncedAt;

  /// Which space this note lives in. Null means the personal space — the
  /// only space a note written before sharing existed could be in, and the
  /// one every note starts in.
  final String? spaceId;

  /// The 32-byte key this note's content is sealed under when it lives in a
  /// shared space. Null for a personal note, which is sealed under the master
  /// key exactly as before sharing existed. Minted the first time the note
  /// moves into a team space, and only then.
  ///
  /// Kept beside the plaintext on local disk, which is no more sensitive than
  /// the plaintext it opens.
  final Uint8List? contentKey;

  /// Bumped every time [contentKey] is replaced, so a stale writer can be
  /// refused by an integer comparison rather than by cryptography.
  final int contentKeyEpoch;

  /// The space's key generation when [contentKey] was minted. A note whose
  /// key predates a removal — its generation is behind the space's — gets a
  /// fresh key on its next write, so the person removed cannot read what is
  /// written after they left.
  final int contentKeyGeneration;

  const Note({
    required this.id,
    required this.body,
    this.formats = const [],
    this.attachments = const [],
    this.drawing,
    required this.createdAt,
    required this.updatedAt,
    this.archivedAt,
    this.hiddenAt,
    this.trashedAt,
    this.syncedAt,
    this.spaceId,
    this.contentKey,
    this.contentKeyEpoch = 1,
    this.contentKeyGeneration = 1,
  });

  static const String untitled = 'New Note';
  static const String untitledDrawing = 'Drawing';

  /// A new note as the person starts it: titled [untitled] on a first line
  /// of its own, with the caret on the line below. The title is ordinary
  /// text, so every surface, device and older build lists it the same way.
  static const String blankBody = '$untitled\n';

  /// The name of the note a day's question is answered in, and what one
  /// starts as: its name, and the line the cursor waits on.
  static const String dayEntryTitle = 'My day';
  static const String dayEntryBody = '$dayEntryTitle\n';

  /// How many characters of a first line a title holds, give or take the
  /// word it ends in; see [titleCut].
  static const int titleLimit = 60;

  /// The most a word that starts within [titleLimit] may carry a title
  /// past it, so that a long address is cut too.
  static const int _titleWordLimit = 80;

  /// How much of [line], in its UTF-16 units, a title holds (KAP-746): all
  /// of it up to [titleLimit] characters, and otherwise every word that
  /// starts within them, never more than 80 characters and never inside
  /// one. A word being typed across the limit stays in the title, so the
  /// editor never moves it out of the title's size halfway through.
  static int titleCut(String line) {
    final characters = line.characters.take(_titleWordLimit + 1).toList();
    if (characters.length <= titleLimit) return line.length;
    bool blank(int at) => characters[at].trim().isEmpty;
    var cut = titleLimit;
    while (cut < characters.length &&
        cut < _titleWordLimit &&
        !blank(cut) &&
        !blank(cut - 1)) {
      cut++;
    }
    return characters.take(cut).join().length;
  }

  /// True when this note is in a shared space rather than the personal one.
  bool get isShared => spaceId != null;
  bool get isArchived => archivedAt != null;
  bool get isHidden => hiddenAt != null;
  bool get isTrashed => trashedAt != null;

  /// When a note in Recently deleted goes for good: [trashKept] after it was
  /// moved there, or after its last edit if that came later. Only a build
  /// from before the trash can edit it there, and the person using that
  /// build has not seen it go.
  DateTime? get trashEndsAt {
    final at = trashedAt;
    if (at == null) return null;
    return (updatedAt.isAfter(at) ? updatedAt : at).add(trashKept);
  }

  bool get isDrawing => drawing != null;

  /// Whether a drawing also holds words beyond its title, which is all of a
  /// drawing's own body. Nothing in the app writes that: it is what is left
  /// where a note was typed in on one device while another made it a drawing.
  bool get hasTextBesideDrawing => isDrawing && body.trim().contains('\n');

  Note copyWith({
    String? body,
    List<NoteFormatRange>? formats,
    List<NoteAttachmentRef>? attachments,
    Object? drawing = _keepDrawing,
    DateTime? updatedAt,
    Object? archivedAt = _keepArchivedAt,
    Object? hiddenAt = _keepHiddenAt,
    Object? trashedAt = _keepTrashedAt,
  }) => Note(
    id: id,
    body: body ?? this.body,
    formats: formats ?? this.formats,
    attachments: attachments ?? this.attachments,
    drawing: identical(drawing, _keepDrawing)
        ? this.drawing
        : drawing as NoteDrawing?,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    archivedAt: identical(archivedAt, _keepArchivedAt)
        ? this.archivedAt
        : archivedAt as DateTime?,
    hiddenAt: identical(hiddenAt, _keepHiddenAt)
        ? this.hiddenAt
        : hiddenAt as DateTime?,
    trashedAt: identical(trashedAt, _keepTrashedAt)
        ? this.trashedAt
        : trashedAt as DateTime?,
    // Deliberately carried over: an edit must not look synced.
    syncedAt: syncedAt,
    spaceId: spaceId,
    contentKey: contentKey,
    contentKeyEpoch: contentKeyEpoch,
    contentKeyGeneration: contentKeyGeneration,
  );

  /// Records that the server now holds this exact revision.
  Note markSynced(DateTime at) => Note(
    id: id,
    body: body,
    formats: formats,
    attachments: attachments,
    drawing: drawing,
    createdAt: createdAt,
    updatedAt: updatedAt,
    archivedAt: archivedAt,
    hiddenAt: hiddenAt,
    trashedAt: trashedAt,
    syncedAt: at,
    spaceId: spaceId,
    contentKey: contentKey,
    contentKeyEpoch: contentKeyEpoch,
    contentKeyGeneration: contentKeyGeneration,
  );

  /// The same note in another space under another key, as a write. A move is
  /// an edit as far as last-writer-wins is concerned, so [updatedAt] moves and
  /// the note goes back to being dirty.
  Note movedTo({
    required String? spaceId,
    required Uint8List? contentKey,
    required int contentKeyEpoch,
    required int contentKeyGeneration,
    required DateTime at,
  }) => Note(
    id: id,
    body: body,
    formats: formats,
    attachments: attachments,
    drawing: drawing,
    createdAt: createdAt,
    updatedAt: at,
    archivedAt: archivedAt,
    hiddenAt: hiddenAt,
    trashedAt: trashedAt,
    syncedAt: null,
    spaceId: spaceId,
    contentKey: contentKey,
    contentKeyEpoch: contentKeyEpoch,
    contentKeyGeneration: contentKeyGeneration,
  );

  /// A new key for the same content, in place. Used when a write has to
  /// rotate the content key: the body is unchanged, the envelope is not.
  Note withKey({
    required Uint8List contentKey,
    required int contentKeyEpoch,
    required int contentKeyGeneration,
  }) => Note(
    id: id,
    body: body,
    formats: formats,
    attachments: attachments,
    drawing: drawing,
    createdAt: createdAt,
    updatedAt: updatedAt,
    archivedAt: archivedAt,
    hiddenAt: hiddenAt,
    trashedAt: trashedAt,
    syncedAt: syncedAt,
    spaceId: spaceId,
    contentKey: contentKey,
    contentKeyEpoch: contentKeyEpoch,
    contentKeyGeneration: contentKeyGeneration,
  );

  /// True when the server does not yet have this revision.
  ///
  /// Compared as epoch milliseconds rather than with `==`, which on [DateTime]
  /// also compares the UTC flag: a timestamp that survived a round trip
  /// through storage is local-flavoured, and would otherwise never look equal
  /// to one that came off the wire as UTC.
  bool get isDirty =>
      syncedAt == null ||
      syncedAt!.millisecondsSinceEpoch != updatedAt.millisecondsSinceEpoch;

  /// First non-empty line, without heading markers or a trailing colon. A
  /// table's row gives its cells' words, as [tableRowWords] reads them.
  ///
  /// A note that opens with a picture or a recording has no words on that
  /// line to take one from, so it looks past it: the first thing typed
  /// underneath names the note, whatever it was that came first.
  ///
  /// With nothing typed at all, a recording can still say what it was about
  /// — its summary's title, or failing that the opening of what it was heard
  /// to say. A picture cannot, and neither can a recording nobody has
  /// transcribed yet, so those wait as [untitled] until there is something to
  /// go on.
  String get title => _titleFrom(_firstNonEmptyLine() ?? _spokenTitle());

  /// [line] as [title] reads it, or [untitled] for no line.
  String _titleFrom(String? line) {
    final fallback = isDrawing ? untitledDrawing : untitled;
    if (line == null) return fallback;

    var text = tableRowWords(line) ?? line.trimLeft();
    text = text.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
    text = text.trimRight();
    if (text.endsWith(':')) {
      text = text.substring(0, text.length - 1).trimRight();
    }
    if (text.isEmpty) return fallback;
    return _cutTitle(text);
  }

  static final _titleTail = RegExp(r'[\s,;:\u2013\u2014-]+$');

  /// What the app calls the note wherever its name shows: in the notes list,
  /// its tabs, the folder tree and Quick find (KAP-893). That is its [title],
  /// except while the first line is still [untitled], as a new note starts:
  /// then it is the first line of words under it, so that notes nobody named
  /// don't all read "New Note". With nothing under it yet, it is [untitled].
  ///
  /// A first line that opens with a quote's `>` or a to-do's box shows its
  /// words without them, and a divider has no words: a note named by one is
  /// named by the first words under it, or as one with none (KAP-1049).
  ///
  /// It is only what shows: the note's first line, its [title] and what it
  /// syncs stay as they are.
  String get name => switch (_named) {
    (_, final words) => _cutTitle(words),
    null => _titleFrom(
      switch (_firstNonEmptyLine()) {
            final line? when !_isDivider(line) => _withoutNameMarks(line),
            _ => null,
          } ??
          _spokenTitle(),
    ),
  };

  /// The index of the line [name] is taken from when that is not [titleLine]:
  /// for a note whose first line is still [untitled] or a divider, the first
  /// one under it with words on it. Null for any other note, and one with no
  /// words under its title.
  int? get nameLine => _named?.$1;

  (int, String)? get _named => _nameIn(body);

  /// The [name] a note whose text is [body] goes by while its first line is
  /// still [untitled], as its header shows it: null for a note with a title
  /// of its own, and [untitled] for one with no words under it yet.
  static String? untitledName(String body) {
    final end = body.indexOf('\n');
    if ((end < 0 ? body : body.substring(0, end)) != untitled) return null;
    return switch (_nameIn(body)) {
      (_, final words) => _cutTitle(words),
      null => untitled,
    };
  }

  /// The [name] a note whose text is [body] goes by while it opens with a
  /// table, as its header shows it over the table: the header's words, as
  /// [title] reads them. Null for any other note.
  static String? tableName(String body) {
    final end = body.indexOf('\n');
    final words = tableRowWords(end < 0 ? body : body.substring(0, end));
    return words == null || words.isEmpty ? null : _cutTitle(words);
  }

  static (int, String)? _nameIn(String body) {
    final lines = body.split('\n');
    final under = lines.first == untitled
        ? 0
        : switch (titleLineIn(body)) {
            final i? when _isDivider(lines[i]) => i,
            _ => null,
          };
    if (under == null) return null;
    for (var i = under + 1; i < lines.length; i++) {
      final words = noteLineWords(
        _withoutNameMarks(
          lines[i].replaceAll(NoteAttachmentRef.placeholder, ''),
        ),
      );
      if (words.isNotEmpty) return (i, words);
    }
    return null;
  }

  static bool _isDivider(String line) => _thematicBreak.hasMatch(
    line.replaceAll(NoteAttachmentRef.placeholder, '').trim(),
  );

  /// [line] without the quote's `>` and the to-do's box [name] leaves out
  /// in front of its words.
  static String _withoutNameMarks(String line) =>
      line.replaceFirst(_quoteMarks, '').replaceFirst(_toDoMark, '');

  /// [text] cut to what a title holds, as [title] cuts its line.
  static String _cutTitle(String text) {
    final cut = titleCut(text);
    if (cut == text.length) return text;
    return '${text.substring(0, cut).replaceFirst(_titleTail, '')}…';
  }

  /// No words, and no strokes if it is a drawing. A blank canvas is as empty
  /// as a blank page.
  bool get isEmpty =>
      (body.trim().isEmpty || body.trim() == untitled) &&
      (drawing?.isEmpty ?? true);

  /// Exactly as "new note" starts it: [blankBody], with no picture,
  /// recording or canvas.
  bool get isBlank =>
      body == blankBody && attachments.isEmpty && drawing == null;

  /// A day's entry exactly as the day's question made it, never touched
  /// since: its name alone, no picture, recording or canvas. Like a blank
  /// new note it is held back from sync and goes once it is left. A note
  /// somebody named "My day" themselves was edited after it was made, so it
  /// is theirs.
  bool get isUntouchedDayEntry =>
      body == dayEntryBody &&
      updatedAt == createdAt &&
      attachments.isEmpty &&
      drawing == null;

  /// Whether the first line is still the title a new note starts with.
  bool get hasDefaultTitle => firstLine == untitled;

  /// The first line exactly as written, without its line break.
  String get firstLine {
    final end = body.indexOf('\n');
    return end < 0 ? body : body.substring(0, end);
  }

  /// Case-insensitive match across every piece of searchable note content.
  ///
  /// Separate words may live in separate lines or attachments. This matters
  /// for outline-shaped notes: searching for a project name from the heading
  /// and a task from a deeply nested line should still find the note. Quoted
  /// text stays one phrase.
  ///
  /// An untitled note is found by what it shows, its [name] and the lines
  /// under it, never by the "New Note" it still opens with (KAP-894). One
  /// with nothing under it shows "New Note", so it is found by that.
  ///
  /// [wordStart] learns whether a match has them there, until one has.
  bool matches(String query, {WordStartCheck? wordStart}) {
    final terms = noteSearchTerms(query);
    if (terms.isEmpty) return true;
    final candidates = _findable().toList(growable: false);
    if (!terms.every(
      (term) =>
          candidates.any((candidate) => candidate.normalized.contains(term)),
    )) {
      return false;
    }
    if (wordStart != null && !wordStart.found) {
      wordStart.found = terms.every(
        (term) => candidates.any(
          (candidate) => _startsAWord(candidate.normalized, term),
        ),
      );
    }
    return true;
  }

  static final _wordCharacter = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);

  /// Walks [text] itself, which takes half as long as [String.indexOf]: a
  /// search none of whose notes starts a word with [term] reads all of them.
  static bool _startsAWord(String text, String term) {
    final first = term.codeUnitAt(0);
    final anywhere = !_inAWord(term, 0);
    final last = text.length - term.length;
    for (var at = 0; at <= last; at++) {
      if (text.codeUnitAt(at) != first || !text.startsWith(term, at)) continue;
      if (anywhere || at == 0 || !_inAWord(text, at - 1)) return true;
    }
    return false;
  }

  /// Whether the character at [index] belongs to a word. Plain letters and
  /// digits answer without the pattern, which every keystroke would otherwise
  /// run for each match inside a word.
  static bool _inAWord(String text, int index) {
    final unit = text.codeUnitAt(index);
    if (unit >= 128) return _wordCharacter.hasMatch(text[index]);
    final lower = unit | 0x20;
    return (lower >= 0x61 && lower <= 0x7a) || (unit >= 0x30 && unit <= 0x39);
  }

  /// What [matches] looks through, each piece lower-cased with its runs of
  /// space as one: what an assistant's read copy of this note searches.
  List<String> get searchTexts => [
    for (final candidate in _findable()) candidate.normalized,
  ];

  /// The line that best explains why this note matched [query].
  ///
  /// The title is already visible above this text in the sidebar, so a nested
  /// line wins a tie. A summary wins over raw transcript speech, and generated
  /// takes are included too: all of them are content the user can see inside
  /// the note even though they are stored on its attachment.
  ///
  /// An untitled note's "New Note" is not what it shows as its name, so it is
  /// never the line (KAP-894), and neither is a line that reads as the
  /// [name] the row already shows (KAP-897): a one-line note says its name
  /// once.
  String? matchSnippet(String query) {
    final terms = noteSearchTerms(query);
    if (terms.isEmpty) return null;
    final candidates = _findable().toList(growable: false);
    if (!terms.every(
      (term) =>
          candidates.any((candidate) => candidate.normalized.contains(term)),
    )) {
      return null;
    }

    final phrase = terms.join(' ');
    final shown = _normalizeNoteSearch(withoutInlineMarks(name));
    String? best;
    var bestScore = -1;
    for (final candidate in candidates) {
      if (candidate.defaultTitle) continue;
      // Its words can match no more than it does as written, so a line
      // that could not beat the best yet is never worked out.
      final written = terms.where(candidate.normalized.contains).length;
      if (written == 0 ||
          written * 1000 + 100 + candidate.priority <= bestScore) {
        continue;
      }
      // A line is shown as its words, so it is chosen for them too: never
      // for a list's marker, a table's pipes or a <br> that is not shown.
      final words = candidate.written
          ? noteSnippetWords(candidate.display)
          : candidate.display;
      final normalized = _normalizeNoteSearch(words);
      if (candidate.written) {
        final bare = _withoutNameMarks(candidate.display);
        final named = bare == candidate.display
            ? normalized
            : _normalizeNoteSearch(noteSnippetWords(bare));
        if (named.replaceFirst(_titleTail, '') == shown) continue;
      }
      final matched = terms.where(normalized.contains).length;
      if (matched == 0) continue;
      final score =
          matched * 1000 +
          (normalized.contains(phrase) ? 100 : 0) +
          candidate.priority;
      if (score > bestScore) {
        best = words;
        bestScore = score;
      }
    }
    return best;
  }

  /// Where in [body] the words of [query] are: the start of the first of
  /// them on the line that holds the most, the earliest such line. Null when
  /// none is in the note's own lines, as for words only its recordings say.
  int? matchOffset(String query) {
    final terms = noteSearchTerms(query);
    if (terms.isEmpty) return null;
    int? best;
    var bestCount = 0;
    var start = 0;
    for (final line in body.split('\n')) {
      final lower = line.toLowerCase();
      final found = [
        for (final term in terms)
          if (lower.indexOf(term) case final at when at >= 0) at,
      ];
      if (found.length > bestCount) {
        bestCount = found.length;
        best = start + found.reduce(math.min);
        if (bestCount == terms.length) break;
      }
      start += line.length + 1;
    }
    return best == null ? null : math.min(best, body.length);
  }

  /// Everything [matches] searches, one line each, as the note shows it: its
  /// own lines, then what its recordings were heard to say.
  String get searchText => readText(const {});

  /// What [matches] looks through: [_searchCandidates] without an untitled
  /// note's hidden "New Note".
  Iterable<_NoteSearchCandidate> _findable() {
    final named = nameLine != null;
    return _searchCandidates().where(
      (candidate) => !(named && candidate.defaultTitle),
    );
  }

  /// What Kapy AI reads of a note: [searchText], so a note found for a word
  /// always carries that word to the model, with what the calculator shows
  /// beside a line after it, as `total → 250`. [results] are by line of
  /// [body], from 0.
  String readText(Map<int, String> results) => _searchCandidates(
    results,
  ).map((candidate) => candidate.display).join('\n');

  Iterable<_NoteSearchCandidate> _searchCandidates([
    Map<int, String> results = const {},
  ]) sync* {
    final titleAt = titleLine;
    for (final (i, line) in body.split('\n').indexed) {
      final text = line.replaceAll(NoteAttachmentRef.placeholder, '').trim();
      if (text.isEmpty) continue;
      final isTitle = i == titleAt;
      final result = results[i];
      yield _NoteSearchCandidate(
        text,
        display: result == null ? text : '$text → $result',
        // A detail line explains a result the visible title cannot.
        priority: isTitle ? 10 : 60,
        written: true,
        defaultTitle: i == 0 && line == untitled,
      );
    }

    for (final ref in attachments) {
      if (ref is NoteMeetingRef) {
        yield* _meetingCandidates(ref);
        continue;
      }
      if (ref is! NoteVoiceRef) continue;
      final summary = ref.summary;
      if (summary != null) {
        yield _NoteSearchCandidate(
          summary.title,
          display: '🎙 ${summary.title.trim()}',
          priority: 50,
        );
        for (final point in summary.points) {
          yield _NoteSearchCandidate(
            point,
            display: '🎙 ${point.trim()}',
            priority: 50,
          );
        }
      }

      final transcript = ref.transcript;
      if (transcript != null) {
        for (final name in transcript.speakers.values) {
          yield _NoteSearchCandidate(
            name,
            display: '🎙 ${name.trim()}',
            priority: 20,
          );
        }
        for (final segment in transcript.segments) {
          yield _NoteSearchCandidate(
            segment.t,
            display: '🎙 ${segment.t.trim()}',
            priority: 20,
          );
        }
      }

      for (final take in ref.takes) {
        yield _NoteSearchCandidate(
          take.text,
          display: '${take.kind.label}: ${take.text.trim()}',
          priority: 40,
        );
        final instruction = take.instruction;
        if (instruction != null) {
          yield _NoteSearchCandidate(
            instruction,
            display: '${take.kind.label}: ${instruction.trim()}',
            priority: 30,
          );
        }
      }
    }
  }

  /// What a meeting recorded in this note came to, then what was said in
  /// it, as the note shows them: its summary, decisions and to-dos weigh as
  /// a voice note's summary does, its words as a transcript's.
  static Iterable<_NoteSearchCandidate> _meetingCandidates(
    NoteMeetingRef ref,
  ) sync* {
    final outline = ref.outline;
    if (outline != null) {
      for (final line in [
        outline.summary,
        for (final decision in outline.decisions) decision.t,
        for (final todo in outline.todos) todo.t,
      ]) {
        if (line.trim().isEmpty) continue;
        yield _NoteSearchCandidate(
          line,
          display: '🎙 ${line.trim()}',
          priority: 50,
        );
      }
    }
    final transcript = ref.transcript;
    if (transcript == null) return;
    for (final name in transcript.speakers.values) {
      yield _NoteSearchCandidate(
        name,
        display: '🎙 ${name.trim()}',
        priority: 20,
      );
    }
    for (final segment in transcript.segments) {
      yield _NoteSearchCandidate(
        segment.t,
        display: '🎙 ${segment.t.trim()}',
        priority: 20,
      );
    }
  }

  /// What the recordings in this note were heard to say, best first.
  ///
  /// A summary anywhere in the note beats raw speech from anywhere in it: the
  /// summary is a phrase somebody would have written, where a transcript
  /// opens with whatever the recording opened with — "um, so" and all. Both
  /// are clamped by [title], which is what keeps a transcript from arriving
  /// as a paragraph.
  ///
  /// A recording with neither is not named here. It used to be listed as
  /// "Voice note", which said what the note held but nothing about it, and
  /// every untranscribed recording said it — a column of identical rows. A
  /// note with nothing to say for itself reads better as a new one.
  String? _spokenTitle() {
    for (final ref in attachments) {
      if (ref is! NoteVoiceRef) continue;
      final title = ref.summary?.title.trim();
      if (title != null && title.isNotEmpty) return title;
    }
    for (final ref in attachments) {
      if (ref is! NoteVoiceRef) continue;
      final said = ref.transcript?.text.trim();
      if (said != null && said.isNotEmpty) return said;
    }
    return null;
  }

  /// The first line with words on it, with attachment anchors taken out.
  ///
  /// A line holding nothing but a picture or a recording is not a title. It
  /// has to be skipped explicitly because U+FFFC is not whitespace, so `trim`
  /// keeps it: without this, a note that opens with a photo is listed under an
  /// invisible character, and one that is *only* a recording is titled with a
  /// box glyph in every sidebar it appears in.
  String? _firstNonEmptyLine() => switch (titleLine) {
    final i? =>
      body.split('\n')[i].replaceAll(NoteAttachmentRef.placeholder, ''),
    null => null,
  };

  /// The index of the line [title] is taken from: the first with words on
  /// it. A code block's fence, with or without its language word, has none,
  /// so a note that opens with code is named by its first line of code.
  /// Null for a note with no words.
  int? get titleLine => titleLineIn(body);

  /// [titleLine] for a note whose text is [body].
  static int? titleLineIn(String body) {
    for (final (i, line) in body.split('\n').indexed) {
      final text = line.replaceAll(NoteAttachmentRef.placeholder, '');
      if (text.trim().isNotEmpty && !isCodeFence(text)) return i;
    }
    return null;
  }

  /// Whether [line] is a code block's fence, with or without its language
  /// word: a line with no words of its own.
  static bool isCodeFence(String line) => _codeFence.hasMatch(line.trim());

  Map<String, Object?> toJson() => {
    'id': id,
    'body': body,
    if (formats.isNotEmpty)
      'formats': formats.map((format) => format.toJson()).toList(),
    if (attachments.isNotEmpty)
      'attachments': attachments.map((ref) => ref.toJson()).toList(),
    if (drawing != null) 'drawing': drawing!.toJson(),
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    if (archivedAt != null) 'archivedAt': archivedAt!.millisecondsSinceEpoch,
    if (hiddenAt != null) 'hiddenAt': hiddenAt!.millisecondsSinceEpoch,
    if (trashedAt != null) 'trashedAt': trashedAt!.millisecondsSinceEpoch,
    // Omitted while null so a store that has never synced stays byte-identical
    // to what earlier builds wrote.
    if (syncedAt != null) 'syncedAt': syncedAt!.millisecondsSinceEpoch,
    // Likewise: a personal note's record is exactly what it always was.
    if (spaceId != null) 'spaceId': spaceId,
    if (contentKey != null) 'contentKey': base64.encode(contentKey!),
    if (contentKey != null) 'contentKeyEpoch': contentKeyEpoch,
    if (contentKey != null) 'contentKeyGeneration': contentKeyGeneration,
  };

  static Note? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final body = raw['body'];
    if (id is! String || body is! String) return null;
    final spaceId = raw['spaceId'];
    final epoch = raw['contentKeyEpoch'];
    final generation = raw['contentKeyGeneration'];
    return Note(
      id: id,
      body: body,
      formats: noteFormatsFromJson(raw['formats'], body.length),
      attachments: noteAttachmentsFromJson(raw['attachments'], body),
      drawing: NoteDrawing.fromJson(raw['drawing']),
      createdAt: _date(raw['createdAt']),
      updatedAt: _date(raw['updatedAt']),
      archivedAt: _optionalDate(raw['archivedAt']),
      hiddenAt: _optionalDate(raw['hiddenAt']),
      trashedAt: _optionalDate(raw['trashedAt']),
      syncedAt: _optionalDate(raw['syncedAt']),
      spaceId: spaceId is String && spaceId.isNotEmpty ? spaceId : null,
      contentKey: _optionalKey(raw['contentKey']),
      contentKeyEpoch: epoch is int && epoch > 0 ? epoch : 1,
      contentKeyGeneration: generation is int && generation > 0
          ? generation
          : 1,
    );
  }

  static DateTime _date(Object? value) =>
      DateTime.fromMillisecondsSinceEpoch(value is int ? value : 0);

  static DateTime? _optionalDate(Object? value) =>
      value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;

  static Uint8List? _optionalKey(Object? value) {
    if (value is! String) return null;
    try {
      final bytes = base64.decode(value);
      return bytes.length == 32 ? bytes : null;
    } on FormatException {
      return null;
    }
  }
}

/// Whether any note a search found has every word of it at the start of a
/// word, not only inside one, as "rent" is inside "current". The search fills
/// it in as it matches, so no note is gone through twice.
class WordStartCheck {
  bool found = false;
}

final RegExp _noteSearchToken = RegExp(r'"([^"]+)"|(\S+)');
final RegExp _noteSearchWhitespace = RegExp(r'\s+');

/// The words of [query] a note must hold, lowercased: each word on its own,
/// and quoted text as one phrase.
List<String> noteSearchTerms(String query) {
  final terms = <String>[];
  for (final match in _noteSearchToken.allMatches(query)) {
    final value = match.group(1) ?? match.group(2)?.replaceAll('"', '');
    if (value == null) continue;
    final normalized = _normalizeNoteSearch(value);
    if (normalized.isNotEmpty && !terms.contains(normalized)) {
      terms.add(normalized);
    }
  }
  return terms;
}

final RegExp _tableRule = RegExp(r'^:?-+:?$');
final RegExp _pipelessRule = RegExp(r'^:?-+:?(?:\s*\|\s*:?-+:?)+$');
final RegExp _cellBreak = RegExp(r'\s*<br\s*/?>\s*', caseSensitive: false);

/// The cells of [line] when it is a row of a markdown table, as a person
/// reads them: without the pipes between them, with `\|` as the pipe it
/// stands for, and a `<br>` as the space between a cell's lines. Empty for
/// the rule under a header, as `--- | ---` is with no pipe at its ends, and
/// null for a line that is no table row.
List<String>? tableRowCells(String line) {
  final row = line.trim();
  if (_pipelessRule.hasMatch(row)) return const [];
  if (row.length < 2 ||
      !row.startsWith('|') ||
      !row.endsWith('|') ||
      row.endsWith(r'\|')) {
    return null;
  }
  final cells = <String>[];
  final cell = StringBuffer();
  for (var i = 1; i < row.length - 1; i++) {
    final char = row[i];
    if (char == r'\' && row[i + 1] == '|') {
      cell.write('|');
      i++;
    } else if (char == '|') {
      cells.add(cell.toString().trim());
      cell.clear();
    } else {
      cell.write(char);
    }
  }
  cells.add(cell.toString().trim());
  if (cells.every(_tableRule.hasMatch)) return const [];
  return [for (final words in cells) words.replaceAll(_cellBreak, ' ').trim()];
}

final RegExp _lineMarks = RegExp(
  r'^(?:#{1,6}(?:\s+|$)|[•◦▪☐☑]\s*|(?:[-*+]|[0-9]{1,9}[.)])(?:\s+\[[ xX]\])?(?:\s+|$))',
);

final RegExp _codeFence = RegExp(r'^(?:```|~~~)');

final RegExp _quoteMarks = RegExp(r'^[ \t]*(?:>[ \t]?)+[ \t]*(?=\S)');

final RegExp _toDoMark = RegExp(r'^[ \t]*(?:[☐☑]|[-*+] \[[ xX]\])[ \t]+(?=\S)');

final RegExp _thematicBreak = RegExp(r'^([-*_])(?:\s*\1){2,}$');

/// [line] as a note's snippet shows it: a table's row as its cells' words,
/// a code block's fence and a rule between paragraphs as nothing, since the
/// note shows no words for them, and any other line without the heading, list
/// or task mark in front of its words.
/// A `#` with no space after it, as in `#launch`, marks no heading, so it
/// stays as the editor shows it.
String noteLineWords(String line) {
  final text = line.trim();
  if (_codeFence.hasMatch(text) || _thematicBreak.hasMatch(text)) return '';
  return tableRowWords(text) ?? text.replaceFirst(_lineMarks, '');
}

/// [line] as a snippet under a note's name shows it: [noteLineWords], with
/// the inline markdown the editor draws rather than shows left out, so
/// "**Bold** item" reads "Bold item" (KAP-902). Only paired markup goes:
/// bold, italic, struck-through, code and a link's brackets and address.
/// A sum's operators, as in "x * 2" or "3*4", pair with nothing and stay.
String noteSnippetWords(String line) => withoutInlineMarks(noteLineWords(line));

/// [text] without the inline markdown the editor hides in it, as
/// [noteSnippetWords] reads a line.
String withoutInlineMarks(String text) {
  if (!_inlineMark.hasMatch(text)) return text;
  final hidden = [
    for (final conceal in MarkdownAnalyzer().analyze(text).conceals)
      if (conceal.reveal == MarkdownReveal.edges) (conceal.start, conceal.end),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  if (hidden.isEmpty) return text;
  final shown = StringBuffer();
  var at = 0;
  for (final (start, end) in hidden) {
    if (start > at) shown.write(text.substring(at, start));
    if (end > at) at = end;
  }
  shown.write(text.substring(at));
  return shown.toString().trim();
}

final RegExp _inlineMark = RegExp(r'[*_~`\[\\<]');

/// [line]'s cells, when it is a table's row, as one line of words: what a
/// note's snippet shows of it. Empty for a row with no words, as the rule
/// under a header is, and null for a line that is no table row.
String? tableRowWords(String line) =>
    tableRowCells(line)?.where((cell) => cell.isNotEmpty).join(' · ');

String _normalizeNoteSearch(String value) =>
    value.toLowerCase().replaceAll(_noteSearchWhitespace, ' ').trim();

class _NoteSearchCandidate {
  _NoteSearchCandidate(
    String text, {
    required this.display,
    required this.priority,
    this.written = false,
    this.defaultTitle = false,
  }) : normalized = _normalizeNoteSearch(text);

  final String normalized;
  final String display;
  final int priority;

  /// One of the note's own lines, rather than something heard in it.
  final bool written;

  /// The "New Note" an untitled note still opens with, which it doesn't
  /// show as its name.
  final bool defaultTitle;
}
