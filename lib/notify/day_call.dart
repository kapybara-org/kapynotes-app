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

/// Where a call's words went.
class DayCallKept {
  const DayCallKept._(this.noteId);

  /// The entry the words went into.
  final String noteId;
}

/// Keeps a call from the day's question in [day]'s entry once it stops,
/// however it stops: ended, put away for writing, or cut off. Once, and
/// only what the person said: see [dayCallWords]. Never once the account's
/// notes were removed from this device: the words go with them.
class DayCallKeeper {
  DayCallKeeper({
    required this.talk,
    required this.day,
    required DayCheckIn checkIn,
    required NotesStore notes,
    required this.onKept,
  }) : _checkIn = checkIn,
       _notes = notes,
       _timesForgotten = notes.timesForgotten {
    talk.addListener(_changed);
    _changed();
  }

  final KapyTalk talk;

  /// The day the question asked about.
  final DateTime day;
  final DayCheckIn _checkIn;
  final NotesStore _notes;
  final int _timesForgotten;

  /// The words went in.
  final void Function(DayCallKept kept) onKept;

  bool _done = false;

  /// What the screen showed as heard that no turn's words have followed
  /// yet: kept when the talk lets it go, as a lost connection does.
  String _unfinished = '';
  int _said = 0;
  String _hearing = '';

  void _changed() {
    final said = talk.lines.where((line) => !line.kapy).length;
    final hearing = talk.hearing.trim();
    if (said != _said) {
      _said = said;
      _unfinished = '';
    } else if (hearing.isEmpty &&
        _hearing.isNotEmpty &&
        !talk.reconnecting &&
        talk.stopped == null) {
      // The listener took those words back; a lost connection would have
      // cleared them while reconnecting.
      _unfinished = '';
    }
    _hearing = hearing;
    if (hearing.isNotEmpty) _unfinished = talk.hearing;
    if (talk.stopped == null) return;
    dispose();
    if (_notes.timesForgotten != _timesForgotten) return;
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
      return DayCallKept._(made.id);
    }
    final before = entry.body;
    final body = hasDayWords(entry)
        ? '${before.trimRight()}\n\n$words'
        : '${Note.dayEntryTitle}\n$words';
    _notes.updateBody(entry.id, body);
    return DayCallKept._(entry.id);
  }

  /// Stops waiting for the call to stop.
  void dispose() {
    if (_done) return;
    _done = true;
    talk.removeListener(_changed);
  }
}
