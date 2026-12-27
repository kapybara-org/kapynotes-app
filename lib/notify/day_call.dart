import '../ai/talk/kapy_talk.dart';
import '../data/note.dart';
import '../data/notes_store.dart';
import 'day_check_in.dart';

/// Whether the day's question offers a call with Kapy: Kapy AI is on,
/// talking is offered to this account, this device can talk, and there is
/// talk time left. While talking is off for everyone it never does, and it
/// never offers a call that would only say the time is used up.
bool dayCallOffered({
  required bool kapyAiOn,
  required bool talkOffered,
  required bool deviceTalks,
  required Duration? talkTimeLeft,
}) =>
    kapyAiOn &&
    talkOffered &&
    deviceTalks &&
    talkTimeLeft != null &&
    talkTimeLeft > Duration.zero;

/// What a call from the day's question leaves in the day's entry: the
/// person's own words as the listener heard them, in the order they said
/// them, one paragraph a turn (the server sends a turn's pieces as each
/// pause comes), and never a word of Kapy's. [unfinished] is what the
/// screen last showed as heard with no turn's words after it, as when the
/// call stopped mid-sentence: the end of the person's turn still open, or
/// a paragraph of its own after Kapy's. Empty when they said nothing.
String dayCallWords(Iterable<TalkLine> lines, {String unfinished = ''}) {
  final turns = <int, List<String>>{};
  TalkLine? last;
  for (final line in lines) {
    last = line;
    final text = line.text.trim();
    if (line.kapy || text.isEmpty) continue;
    (turns[line.turn] ??= []).add(text);
  }
  final paragraphs = [for (final pieces in turns.values) pieces.join(' ')];
  final rest = unfinished.trim();
  if (rest.isNotEmpty) {
    if (last != null && !last.kapy && paragraphs.isNotEmpty) {
      paragraphs.last = '${paragraphs.last} $rest';
    } else {
      paragraphs.add(rest);
    }
  }
  return paragraphs.join('\n\n');
}

/// What a call put in a day's entry, to take back with Undo.
class DayCallKept {
  DayCallKept._(this._notes, this.noteId, this._before, this._after);

  final NotesStore _notes;

  /// The entry the words went into.
  final String noteId;

  /// The entry's words before the call, or null when the call made it.
  final String? _before;
  final String _after;

  /// Takes back exactly what the call added: the entry as it was, or no
  /// entry when the call made it. Nothing once the entry was changed since.
  void undo() {
    final note = _notes.byId(noteId);
    if (note == null || note.body != _after) return;
    final before = _before;
    if (before == null) {
      _notes.delete(noteId);
    } else {
      _notes.updateBody(noteId, before);
    }
  }
}

/// Keeps a call from the day's question in [day]'s entry once it stops,
/// however it stops: ended, put away for writing, or cut off. Once, and
/// only what the person said: see [dayCallWords].
class DayCallKeeper {
  DayCallKeeper({
    required this.talk,
    required this.day,
    required DayCheckIn checkIn,
    required NotesStore notes,
    required this.onKept,
  }) : _checkIn = checkIn,
       _notes = notes {
    talk.addListener(_changed);
    _changed();
  }

  final KapyTalk talk;

  /// The day the question asked about.
  final DateTime day;
  final DayCheckIn _checkIn;
  final NotesStore _notes;

  /// The words went in.
  final void Function(DayCallKept kept) onKept;

  bool _done = false;

  /// What the screen showed as heard that no turn's words have followed
  /// yet: kept when the talk lets it go, as a lost connection does.
  String _unfinished = '';
  int _said = 0;

  void _changed() {
    final said = talk.lines.where((line) => !line.kapy).length;
    if (said != _said) {
      _said = said;
      _unfinished = '';
    }
    if (talk.hearing.trim().isNotEmpty) _unfinished = talk.hearing;
    if (talk.stopped == null) return;
    dispose();
    final kept = keep(dayCallWords(talk.lines, unfinished: _unfinished));
    if (kept != null) onKept(kept);
  }

  /// Puts [words] at the end of the day's entry, under its name when it
  /// has nothing else, or in a new one. Null when there are none.
  DayCallKept? keep(String words) {
    if (words.isEmpty) return null;
    final entry = _checkIn.entryOf(day);
    if (entry == null) {
      final made = _checkIn.makeEntry(day);
      final body = '${Note.dayEntryTitle}\n$words';
      _notes.updateBody(made.id, body);
      return DayCallKept._(_notes, made.id, null, body);
    }
    final before = entry.body;
    final body = hasDayWords(entry)
        ? '${before.trimRight()}\n\n$words'
        : '${Note.dayEntryTitle}\n$words';
    _notes.updateBody(entry.id, body);
    return DayCallKept._(_notes, entry.id, before, body);
  }

  /// Stops waiting for the call to stop.
  void dispose() {
    if (_done) return;
    _done = true;
    talk.removeListener(_changed);
  }
}
