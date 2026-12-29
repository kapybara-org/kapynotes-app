import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ai/answer_engine.dart';
import '../ai/kapy_ai.dart';
import '../calendar/calendar_model.dart';
import '../data/local_store.dart';
import '../data/note_attachment.dart';
import '../data/notes_store.dart';
import '../speech/transcriber.dart';
import 'meeting_language.dart';
import '../sync/aead.dart';
import 'meeting_folder.dart';
import 'meeting_outline.dart';
import 'meeting_words.dart';

/// Puts a meeting's [ref] into the note it belongs to, [event]'s when it
/// was a meeting on the calendar, made now if it has none, and answers that
/// note's id. Null when there's nowhere it can go.
typedef MeetingNotePlacer =
    Future<String?> Function(
      NoteMeetingRef ref,
      MeetingAbout about,
      CalendarEvent? event,
    );

/// The model Kapy AI answers with, and what it answers through; null when
/// the person has no AI, or none that can write now. Asked once Kapy AI
/// knows which models this computer has, so a recording that ends before
/// it has looked still gets its outline.
typedef MeetingNoteAi =
    FutureOr<({AnswerEngine engine, KapyModel model})?> Function();

/// What the live control is told as a recording that just ended is
/// written up, once for each.
sealed class MeetingNoteNews {
  const MeetingNoteNews(this.noteId, this.about);
  final String noteId;
  final MeetingAbout about;
}

/// Being written: [left] is how long that should take, judged by how fast
/// this computer wrote down earlier recordings; null before it has. With
/// [notes], a summary is written too; without, only the words. Never told
/// for a recording this computer can't write down now.
class MeetingNoteWriting extends MeetingNoteNews {
  const MeetingNoteWriting(
    super.noteId,
    super.about, {
    required this.left,
    required this.notes,
  });
  final Duration? left;
  final bool notes;
}

/// As complete as it gets on this computer, for now: [ref] says what it
/// holds. Words this computer can't write yet, or a summary waiting for the
/// internet, may come later, unannounced.
class MeetingNoteSettled extends MeetingNoteNews {
  const MeetingNoteSettled(super.noteId, super.about, this.ref);
  final NoteMeetingRef ref;
}

/// One meeting being written up, as kept across launches.
@immutable
class MeetingNoteJob {
  const MeetingNoteJob({
    required this.folder,
    required this.noteId,
    required this.hash,
    required this.about,
    this.attempts = 0,
    this.nextAt = 0,
    this.language,
    this.begun = 0,
  });

  /// The recording's folder on this computer.
  final String folder;
  final String noteId;
  final String hash;
  final MeetingAbout about;
  final int attempts;

  /// Epoch milliseconds before which it isn't tried again.
  final int nextAt;

  /// The language its words are written down in, ISO-639-1, when the
  /// person chose one for this recording; else the one in Settings › Voice.
  final String? language;

  /// Launches that began writing it up and were gone before they were
  /// through: crashes, a quit having set it back.
  final int begun;

  MeetingNoteJob later(int attempts, int nextAt) => MeetingNoteJob(
    folder: folder,
    noteId: noteId,
    hash: hash,
    about: about,
    attempts: attempts,
    nextAt: nextAt,
    language: language,
    begun: begun,
  );

  MeetingNoteJob withBegun(int begun) => MeetingNoteJob(
    folder: folder,
    noteId: noteId,
    hash: hash,
    about: about,
    attempts: attempts,
    nextAt: nextAt,
    language: language,
    begun: begun,
  );

  Map<String, Object?> toJson() => {
    'folder': folder,
    'noteId': noteId,
    'hash': hash,
    'title': about.title,
    'startedAt': about.startedAt.millisecondsSinceEpoch,
    'people': about.people,
    'attempts': attempts,
    'nextAt': nextAt,
    if (language != null) 'language': language,
    if (begun > 0) 'begun': begun,
  };

  static MeetingNoteJob? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final folder = raw['folder'];
    final noteId = raw['noteId'];
    final hash = raw['hash'];
    final title = raw['title'];
    final startedAt = raw['startedAt'];
    final people = raw['people'];
    final attempts = raw['attempts'];
    final nextAt = raw['nextAt'];
    final language = raw['language'];
    final begun = raw['begun'];
    if (folder is! String ||
        noteId is! String ||
        hash is! String ||
        title is! String ||
        startedAt is! int) {
      return null;
    }
    return MeetingNoteJob(
      folder: folder,
      noteId: noteId,
      hash: hash,
      about: MeetingAbout(
        title: title,
        startedAt: DateTime.fromMillisecondsSinceEpoch(startedAt),
        people: [if (people is List) ...people.whereType<String>()],
      ),
      attempts: attempts is int ? attempts : 0,
      nextAt: nextAt is int ? nextAt : 0,
      language: language is String ? language : null,
      begun: begun is int ? begun : 0,
    );
  }
}

/// Turns each kept meeting recording into its note: the words, written
/// down on this computer, then the summary, decisions, to-dos and timeline
/// from Kapy AI.
///
/// A queue kept on disk, so a quit or a crash halfway picks up where it
/// was on the next launch, and a meeting recorded offline is written up
/// once the computer is back. Nothing here needs the sound to leave the
/// computer, and nobody without AI is stuck: their note has the words and
/// the timeline of what was recorded.
class MeetingNotes extends ChangeNotifier {
  MeetingNotes({
    required LocalStore store,
    required NotesStore notes,
    required Transcriber? Function() transcriber,
    required MeetingNoteAi ai,
    required this.device,
    this.folders,
    this.language,
    this.keepSound,
    this.wordsTakeAtMost = wordsTakeAtMostHere,
    DateTime Function()? now,
  }) : _store = store,
       _notes = notes,
       _transcriber = transcriber,
       _ai = ai,
       _now = now ?? DateTime.now;

  final LocalStore _store;
  final NotesStore _notes;
  final Transcriber? Function() _transcriber;
  final MeetingNoteAi _ai;
  final DateTime Function() _now;

  /// What this computer is called, said where the sound is.
  final String Function() device;

  /// Where this computer keeps its meeting recordings.
  final Future<Directory> Function()? folders;

  /// Whether this computer can write meetings down in the chosen language,
  /// and its recognisers held to another.
  final MeetingLanguage? language;

  /// How long this computer keeps a recording's sound, as Settings ›
  /// Meetings says; null keeps it always. A note waiting to be written
  /// down says until when.
  final Duration? Function()? keepSound;

  /// The longest writing down a track of so many milliseconds may take
  /// before it is given up on and tried again.
  final Duration Function(int soundMs) wordsTakeAtMost;

  /// Far more than the minute and a half two hours take on a computer at
  /// rest.
  static Duration wordsTakeAtMostHere(int soundMs) =>
      const Duration(minutes: 10) + Duration(milliseconds: soundMs);

  /// [ref]'s sound, where this computer still has it.
  Future<MeetingTracks?> soundOf(NoteMeetingRef ref) async {
    final folders = this.folders;
    if (folders == null || !MeetingFolder.name.hasMatch(ref.folder)) {
      return null;
    }
    try {
      final dir = Directory('${(await folders()).path}/${ref.folder}');
      if (!await dir.exists()) return null;
      final folder = MeetingFolder(dir);
      if (await folder.unfinished) return null;
      final tracks = await folder.finish();
      if (tracks == null || (tracks.call == null && tracks.room == null)) {
        return null;
      }
      return tracks;
    } catch (_) {
      return null;
    }
  }

  /// Puts a ref in its note, set as soon as there is somewhere to put it,
  /// whatever the window is doing; while none is, or while there is no room
  /// for a note, a recording waits in its folder, across launches, until
  /// [placerReady].
  MeetingNotePlacer? placer;

  /// Set by the window while it shows notes: puts a ref into its note's
  /// editor when the note is open in one, and says whether it did.
  bool Function(String noteId, NoteMeetingRef ref)? intoEditor;

  /// Set by the window while it shows notes: whether a note is open in it
  /// while it is the window in front.
  bool Function(String noteId)? inFront;

  static const String _key = 'meetingNotes.v1';
  static const String _waitingKey = 'meetingNotes.waiting.v1';
  static const String _paceKey = 'meetingNotes.pace.v1';

  /// Told as each recording that just ended is written up. A recording
  /// that waited for room, or one picked up after a quit, is written up
  /// without a word.
  void Function(MeetingNoteNews news)? onNews;

  /// The recordings [onNews] still owes a [MeetingNoteSettled], by hash.
  final Set<String> _announced = {};

  /// Says, once for each recording that has to wait for room for its note,
  /// why: the notice New note shows at the limit.
  VoidCallback? noRoom;

  /// The waiting recordings [noRoom] has been said for, by folder.
  final Set<String> _told = {};
  static const int maxAttempts = 6;

  /// Launches gone while writing a recording up, before it is given up on
  /// with its sound in its note and Try again: a crash that comes back
  /// every time can't take every launch with it.
  static const int crashesBeforeGivingUp = 2;
  static const Duration firstWait = Duration(seconds: 30);
  static const Duration longestWait = Duration(minutes: 30);

  final List<MeetingNoteJob> _jobs = [];
  final List<({MeetingTracks tracks, MeetingAbout about, CalendarEvent? event})>
  _waiting = [];
  bool _loaded = false;
  bool _pickedUp = false;
  bool _placing = false;
  bool _draining = false;
  bool _again = false;

  /// Disposed with the app: a piece of work under way ends there, saving
  /// and telling nothing; the next launch picks its job up again.
  bool _disposed = false;
  Timer? _wakeup;

  List<MeetingNoteJob> get jobs => List.unmodifiable(_jobs);

  /// Lets go of every recording waiting for a note or being written up, for
  /// the account's data was removed from this device and their folders with
  /// it.
  void forgetEverything() {
    _jobs.clear();
    _waiting.clear();
    _told.clear();
    _save();
  }

  /// Removes the recordings made here that neither a note in [live], by
  /// folder, nor this writer holds: [MeetingFolder.sweepUnowned], at once
  /// for those [released]. Answers how many went.
  Future<int> sweep(Set<String> live, [Set<String> released = const {}]) async {
    final folders = this.folders;
    if (folders == null) return 0;
    final root = await folders();
    return MeetingFolder.sweepUnowned(
      root,
      owned: {
        ...live,
        ...await held(),
        // Not in a note yet, whatever its age: [unplaced] gives it one.
        for (final folder in await MeetingFolder.unplacedIn(root))
          folder.dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
      },
      released: released,
      now: _now(),
    );
  }

  /// The recordings this writer still holds, by folder name: waiting for
  /// a note, or being written into a note that still holds them. A job
  /// whose note has gone, past Recently deleted, holds nothing, even while
  /// it waits for the speech model before it is next worked.
  Future<Set<String>> held() async {
    await open();
    return {
      for (final path in [
        ...waiting,
        for (final job in _jobs)
          if (_ref(job) != null) job.folder,
      ])
        Directory(path).uri.pathSegments.lastWhere((s) => s.isNotEmpty),
    };
  }

  /// The recordings still waiting for a note, by folder.
  List<String> get waiting => [
    for (final held in _waiting) held.tracks.folder.path,
  ];

  /// Whether [hash]'s words or outline are being written now or later.
  bool writing(String hash) => _jobs.any((job) => job.hash == hash);

  Future<void> open() async {
    await _store.load();
    if (_loaded) return;
    _loaded = true;
    final raw = _store.data[_key];
    if (raw is List) {
      for (final item in raw) {
        if (MeetingNoteJob.fromJson(item) case final job?) _jobs.add(job);
      }
    }
    final waited = _store.data[_waitingKey];
    if (waited is! List) return;
    for (final item in waited) {
      // The same shape as a job, without its note.
      final job = MeetingNoteJob.fromJson(
        item is Map ? {...item, 'noteId': '', 'hash': ''} : item,
      );
      if (job == null ||
          _waiting.any((w) => w.tracks.folder.path == job.folder)) {
        continue;
      }
      try {
        final tracks = await MeetingFolder(Directory(job.folder)).finish();
        if (tracks != null) {
          _waiting.add((tracks: tracks, about: job.about, event: null));
          if (item case {'told': true}) _told.add(job.folder);
        }
      } catch (_) {
        continue;
      }
    }
  }

  void _save() {
    if (_disposed) return;
    _store.put(_key, [for (final job in _jobs) job.toJson()]);
    _store.put(_waitingKey, [
      for (final held in _waiting)
        {
          ...MeetingNoteJob(
            folder: held.tracks.folder.path,
            noteId: '',
            hash: '',
            about: held.about,
          ).toJson(),
          if (_told.contains(held.tracks.folder.path)) 'told': true,
        }..removeWhere((key, _) => key == 'noteId' || key == 'hash'),
    ]);
    notifyListeners();
  }

  /// A recording that was kept: placed in its meeting's note, then written
  /// up. [about] names the meeting it was, or the call when no meeting was
  /// on.
  Future<void> add(
    MeetingTracks tracks,
    MeetingAbout about, {
    CalendarEvent? event,
    bool announce = true,
  }) async {
    final placing = _place(tracks, about, event: event, announce: announce);
    _beingPlaced.add(placing);
    try {
      await placing;
    } finally {
      _beingPlaced.remove(placing);
    }
    await drain();
  }

  /// Recordings being placed: a quit waits for them to have their jobs,
  /// not for them to be written up.
  final Set<Future<void>> _beingPlaced = {};

  /// Writes the jobs to disk once every recording being placed has its
  /// own, before the app quits: left on the store's timer, a quit straight
  /// after a recording ended kept the note at "Writing down what was said"
  /// with no job to write it.
  Future<void> flush() async {
    await Future.wait([..._beingPlaced]);
    // A quit while a recording is written up isn't a crash.
    if (_working case (:final hash, :final begun)) _setBegun(hash, begun);
    await _store.flush();
  }

  /// The job being written up now, and its [MeetingNoteJob.begun] before.
  ({String hash, int begun})? _working;

  /// What [placeUnplaced] found launches gone while placing, by folder:
  /// the [MeetingNoteJob.begun] its job starts with.
  final Map<String, int> _goneWhilePlacing = {};

  void _setBegun(String hash, int begun) {
    final index = _jobs.indexWhere((held) => held.hash == hash);
    if (index < 0 || _jobs[index].begun == begun) return;
    _jobs[index] = _jobs[index].withBegun(begun);
    _save();
  }

  Future<void> _place(
    MeetingTracks tracks,
    MeetingAbout about, {
    CalendarEvent? event,
    required bool announce,
  }) async {
    await open();
    if (!_waiting.any(
      (held) => held.tracks.folder.path == tracks.folder.path,
    )) {
      _waiting.add((tracks: tracks, about: about, event: event));
      _save();
    }
    await _placeWaiting(fresh: announce ? tracks.folder.path : null);
  }

  /// Places recordings that waited for a window. The one in [fresh] just
  /// ended, and is announced if it goes straight into its note.
  Future<void> _placeWaiting({String? fresh}) async {
    final placer = this.placer;
    if (placer == null) return;
    if (_placing) {
      // Placed by the round under way, once through what it started with.
      _placeAgain = true;
      _freshAgain = fresh ?? _freshAgain;
      return;
    }
    _placing = true;
    try {
      var next = fresh;
      do {
        _placeAgain = false;
        _freshAgain = null;
        await _placeEach(placer, fresh: next);
        next = _freshAgain;
      } while (_placeAgain);
    } finally {
      _placing = false;
    }
  }

  /// Whether a recording came to wait while [_placeWaiting] was under way,
  /// and the one of them that just ended.
  bool _placeAgain = false;
  String? _freshAgain;

  Future<void> _placeEach(MeetingNotePlacer placer, {String? fresh}) async {
    for (final held in [..._waiting]) {
      final (:tracks, :about, :event) = held;
      final hash =
          '${NoteMeetingRef.hashPrefix}${tracks.folder.uri.pathSegments.where((s) => s.isNotEmpty).last}';
      if (_jobs.any((job) => job.hash == hash)) {
        _waiting.remove(held);
        _save();
        continue;
      }
      final ref = NoteMeetingRef(
        offset: 0,
        hash: hash,
        key: randomKey(),
        startedAt: tracks.startedAt.millisecondsSinceEpoch,
        durationMs: meetingLengthOf(tracks),
        stage: MeetingNoteStage.words,
        gaps: meetingGapsOf(tracks),
        device: device(),
        stoppedQuiet: tracks.stoppedQuiet,
      );
      final noteId = await placer(ref, about, event);
      // No room for a note yet: it waits for the next [placerReady].
      if (noteId == null) {
        if (_told.add(tracks.folder.path)) {
          _save();
          noRoom?.call();
        }
        continue;
      }
      _waiting.remove(held);
      unawaited(_placedOnDisk(MeetingFolder(tracks.folder), noteId));
      final waited = _told.remove(tracks.folder.path);
      _jobs.add(
        MeetingNoteJob(
          folder: tracks.folder.path,
          noteId: noteId,
          hash: hash,
          about: about,
          begun: _goneWhilePlacing.remove(tracks.folder.path) ?? 0,
        ),
      );
      _save();
      if (tracks.folder.path == fresh && !waited) {
        _announced.add(hash);
        // A drain that settled it meanwhile has said Ready already.
        final canWrite = await _canWrite(tracks);
        final notes = canWrite && await _ai() != null;
        if (canWrite && _announced.contains(hash) && !_disposed) {
          onNews?.call(
            MeetingNoteWriting(
              noteId,
              about,
              left: _timeFor(tracks),
              notes: notes,
            ),
          );
        }
      }
    }
  }

  /// Notes in [folder] that its recording's note, [noteId], is on disk,
  /// with its job, once they are: until then a crash would leave it with
  /// no note and nothing to say it ever had one, for [placeUnplaced].
  Future<void> _placedOnDisk(MeetingFolder folder, String noteId) async {
    try {
      await folder.goingInto(noteId);
      await _notes.flush();
      await _store.flush();
      await folder.markPlaced();
    } catch (_) {
      // Found by [placeUnplaced] at the next launch, and placed then.
    }
  }

  /// Gives each finished recording a crash or a quit in the moment after
  /// it ended left with no note on disk its note, once the notes are read:
  /// [meetingAt]'s meeting's, the one on the calendar when it started, or
  /// one of its own, [about] naming it. Quietly: the note is simply there.
  /// Not one a note holds, or held until it was deleted, which is noted as
  /// placed, nor one this writer holds already. One that launches were
  /// gone while placing is written up as one they were gone while writing.
  Future<void> placeUnplaced({
    required MeetingAbout Function(DateTime startedAt, CalendarEvent? event)
    about,
    Future<CalendarEvent?> Function(DateTime startedAt)? meetingAt,
  }) async {
    final folders = this.folders;
    if (folders == null || !_notes.isLoaded) return;
    await open();
    final placing = <Future<void>>[];
    try {
      final live = _notes.liveMeetingFolders;
      final held = await this.held();
      for (final folder in await MeetingFolder.unplacedIn(await folders())) {
        final name = folder.dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        final noteId = await folder.goingIntoNote;
        if (live.contains(name) ||
            (noteId != null &&
                (_notes.byId(noteId) != null ||
                    _notes.tombstones.any((stone) => stone.id == noteId)))) {
          await folder.markPlaced();
          continue;
        }
        if (held.contains(name)) continue;
        final tracks = await folder.finish();
        if (tracks == null) continue;
        // The launch the recording ended in was gone before it had a note.
        _goneWhilePlacing[folder.path] = 1 + await folder.tryPlacing();
        CalendarEvent? event;
        try {
          event = await meetingAt?.call(tracks.startedAt);
        } catch (_) {
          event = null;
        }
        placing.add(
          add(
            tracks,
            about(tracks.startedAt, event),
            event: event,
            announce: false,
          ),
        );
      }
    } on FileSystemException {
      // Looked for again at the next launch.
    }
    await Future.wait(placing);
  }

  /// Whether this computer can write [tracks] down now.
  Future<bool> _canWrite(MeetingTracks tracks) async {
    if (tracks.call == null && tracks.room == null) return false;
    final transcriber = _transcriber();
    if (transcriber == null) return false;
    try {
      return await transcriber.readiness() == TranscriberReadiness.ready;
    } on Exception {
      return false;
    }
  }

  /// How long writing [tracks] down should take on this computer, from how
  /// long earlier ones took for each minute of sound.
  Duration? _timeFor(MeetingTracks tracks) {
    final pace = _store.data[_paceKey];
    if (pace is! num || pace <= 0) return null;
    final sound = _soundOf(tracks);
    return Duration(milliseconds: (sound * pace).round());
  }

  /// The sound in [tracks] to write down, every track's.
  static int _soundOf(MeetingTracks tracks) =>
      meetingLengthOf(tracks) *
      [tracks.call, tracks.room].whereType<File>().length;

  /// Remembers how long writing [sound] milliseconds down took.
  void _paced(int sound, Duration took) {
    if (sound <= 0 || _disposed) return;
    final now = took.inMilliseconds / sound;
    final before = _store.data[_paceKey];
    _store.put(
      _paceKey,
      before is num && before > 0 ? (before + now) / 2 : now,
    );
  }

  /// Tells [onNews], once, that [job]'s note is as complete as it gets
  /// here for now.
  void _settled(MeetingNoteJob job) {
    if (!_announced.remove(job.hash) || _disposed) return;
    final ref = _ref(job);
    if (ref == null) return;
    onNews?.call(MeetingNoteSettled(job.noteId, job.about, ref));
  }

  /// The window's [placer] is there now: what waited for it is placed,
  /// and what a note says is still being written gets its job back.
  Future<void> placerReady() async {
    await open();
    await _pickUp();
    await _placeWaiting();
    await drain();
  }

  /// Once the notes are loaded: a recording a note says is still being
  /// written on this computer, with no job for it, as a quit before the
  /// jobs reached the disk left one, gets its job again while its sound is
  /// here, and says it couldn't be written down once it isn't.
  Future<void> _pickUp() async {
    final folders = this.folders;
    if (_pickedUp || folders == null || !_notes.isLoaded) return;
    _pickedUp = true;
    final String root;
    try {
      root = (await folders()).path;
    } catch (_) {
      return;
    }
    var changed = false;
    for (final note in [..._notes.allNotes]) {
      for (final ref in note.attachments.whereType<NoteMeetingRef>()) {
        if (!_stillWriting(ref) ||
            _jobs.any((job) => job.hash == ref.hash) ||
            !MeetingFolder.name.hasMatch(ref.folder)) {
          continue;
        }
        final folder = Directory('$root/${ref.folder}');
        if (await folder.exists()) {
          _jobs.add(
            MeetingNoteJob(
              folder: folder.path,
              noteId: note.id,
              hash: ref.hash,
              about: MeetingAbout(
                title: note.title,
                startedAt: DateTime.fromMillisecondsSinceEpoch(ref.startedAt),
              ),
            ),
          );
          changed = true;
        } else if (ref.device == device()) {
          _notes.updateAttachment(
            note.id,
            ref.hash,
            (current) => current is NoteMeetingRef
                ? current.copyWith(stage: MeetingNoteStage.unwritten)
                : current,
            touch: true,
          );
        }
      }
    }
    if (changed) _save();
  }

  static bool _stillWriting(NoteMeetingRef ref) => switch (ref.stage) {
    MeetingNoteStage.words ||
    MeetingNoteStage.outline ||
    MeetingNoteStage.needsSpeech => true,
    _ => false,
  };

  /// Whether [ref]'s sound is still on this computer, so that what
  /// couldn't be written down can be tried again.
  Future<bool> hasSound(NoteMeetingRef ref) async {
    final folders = this.folders;
    if (folders == null || !MeetingFolder.name.hasMatch(ref.folder)) {
      return false;
    }
    try {
      final dir = Directory('${(await folders()).path}/${ref.folder}');
      return await dir.exists() &&
          await MeetingFolder(dir).soundKeptDays == null;
    } catch (_) {
      return false;
    }
  }

  /// Writes [ref], in [noteId], up again: Try again, where it couldn't be.
  /// From its sound when its words couldn't be written down, which is false
  /// when the sound isn't here any more; from its words when only the
  /// summary, decisions and to-dos couldn't be. With [language], its words
  /// are written down in that one, whatever Settings › Voice says.
  Future<bool> writeAgain(
    String noteId,
    NoteMeetingRef ref, {
    String? language,
  }) async {
    await open();
    final held = _jobs.indexWhere((job) => job.hash == ref.hash);
    if (held >= 0) {
      if (language != null) {
        final job = _jobs[held];
        _jobs[held] = MeetingNoteJob(
          folder: job.folder,
          noteId: job.noteId,
          hash: job.hash,
          about: job.about,
          language: language,
        );
        _save();
        unawaited(drain());
      }
      return true;
    }
    if (ref.transcript == null && !await hasSound(ref)) return false;
    final note = _notes.byId(noteId);
    if (note == null) return false;
    final job = MeetingNoteJob(
      folder: '${(await folders!()).path}/${ref.folder}',
      noteId: noteId,
      hash: ref.hash,
      about: MeetingAbout(
        title: note.title,
        startedAt: DateTime.fromMillisecondsSinceEpoch(ref.startedAt),
      ),
      language: language,
    );
    _jobs.add(job);
    _update(
      job,
      (ref) => ref.copyWith(
        stage: ref.transcript == null
            ? MeetingNoteStage.words
            : MeetingNoteStage.outline,
      ),
    );
    _save();
    unawaited(drain());
    return true;
  }

  /// Works through every job that is due, one at a time.
  Future<void> drain() async {
    await open();
    if (_draining) {
      _again = true;
      return;
    }
    _draining = true;
    try {
      do {
        _again = false;
        for (final job in [..._jobs]) {
          if (_disposed) return;
          if (job.nextAt > _now().millisecondsSinceEpoch) continue;
          await _work(job);
        }
      } while (_again);
    } finally {
      _draining = false;
      _scheduleWakeup();
    }
  }

  void _scheduleWakeup() {
    _wakeup?.cancel();
    if (_jobs.isEmpty || _disposed) return;
    final next = _jobs.map((job) => job.nextAt).reduce((a, b) => a < b ? a : b);
    final wait = next - _now().millisecondsSinceEpoch;
    if (wait <= 0) return;
    _wakeup = Timer(Duration(milliseconds: wait), () => unawaited(drain()));
  }

  NoteMeetingRef? _ref(MeetingNoteJob job) {
    for (final ref in _notes.byId(job.noteId)?.attachments ?? const []) {
      if (ref is NoteMeetingRef && ref.hash == job.hash) return ref;
    }
    return null;
  }

  void _update(MeetingNoteJob job, NoteMeetingRef Function(NoteMeetingRef) to) {
    _notes.updateAttachment(
      job.noteId,
      job.hash,
      (current) => current is NoteMeetingRef ? to(current) : current,
      touch: true,
    );
  }

  void _finish(MeetingNoteJob job) {
    _jobs.removeWhere((held) => held.hash == job.hash);
    _save();
  }

  /// Tries [job] again later, or gives up after [maxAttempts]. Being
  /// [offline] never gives up: the outline comes once the computer is back,
  /// however long that takes, asked for no more often than the last tries.
  void _retry(MeetingNoteJob job, {bool offline = false}) {
    var attempts = job.attempts + 1;
    if (offline) {
      if (attempts >= maxAttempts) attempts = maxAttempts - 1;
    } else if (attempts >= maxAttempts) {
      return _giveUp(job);
    }
    var wait = firstWait * (1 << (attempts - 1));
    if (wait > longestWait) wait = longestWait;
    final index = _jobs.indexWhere((held) => held.hash == job.hash);
    if (index < 0) return;
    _jobs[index] = job.later(attempts, _now().add(wait).millisecondsSinceEpoch);
    _save();
  }

  /// The note says it's as complete as it will be: with its words, done;
  /// without them, that they couldn't be written down.
  void _giveUp(MeetingNoteJob job) {
    _update(
      job,
      (ref) => ref.copyWith(
        stage: ref.transcript == null
            ? MeetingNoteStage.unwritten
            : MeetingNoteStage.done,
      ),
    );
    _settled(job);
    _finish(job);
  }

  Future<void> _work(MeetingNoteJob job) async {
    final ref = _ref(job);
    // The note or the recording in it was deleted: nothing to write into.
    if (ref == null) return _finish(job);
    switch (ref.stage) {
      case MeetingNoteStage.words ||
          MeetingNoteStage.needsSpeech ||
          MeetingNoteStage.outline:
        if (job.begun >= crashesBeforeGivingUp) return _giveUp(job);
        // On disk before anything that could take the app with it.
        _working = (hash: job.hash, begun: job.begun);
        _setBegun(job.hash, job.begun + 1);
        await _store.flush();
        try {
          if (ref.stage == MeetingNoteStage.outline) {
            await _writeOutline(job, ref);
          } else {
            await _writeWords(job, ref);
          }
        } finally {
          _working = null;
          _setBegun(job.hash, 0);
        }
      case MeetingNoteStage.done ||
          MeetingNoteStage.nothingSaid ||
          MeetingNoteStage.unwritten ||
          MeetingNoteStage.soundGone:
        _finish(job);
    }
  }

  Future<void> _writeWords(MeetingNoteJob job, NoteMeetingRef ref) async {
    final transcriber = switch ((job.language, language)) {
      (final chosen?, final language?) => language.transcriberIn(chosen),
      _ => _transcriber(),
    };
    final folder = MeetingFolder(Directory(job.folder));
    final MeetingTracks? tracks;
    final int? keptDays;
    try {
      tracks = await folder.finish();
      // Read after the tracks: a sweep between the two leaves a folder that
      // says its sound went, never one that seems to have heard nothing.
      keptDays = await folder.soundKeptDays;
    } on FileSystemException {
      return _retry(job);
    }
    if (keptDays case final days?) {
      // Its sound went as the setting says while it waited: the note says
      // so, and offers nothing that would need it.
      _update(
        job,
        (ref) => ref.copyWith(
          stage: MeetingNoteStage.soundGone,
          language: null,
          soundUntil: ref.startedAt + Duration(days: days).inMilliseconds,
        ),
      );
      _settled(job);
      return _finish(job);
    }
    if (tracks == null || (tracks.call == null && tracks.room == null)) {
      _update(job, (ref) => ref.copyWith(stage: MeetingNoteStage.nothingSaid));
      _settled(job);
      return _finish(job);
    }
    final readiness = await transcriber?.readiness();
    if (transcriber == null || readiness != TranscriberReadiness.ready) {
      // Waits, with its sound, for the speech model, whose download drains
      // again, or for a language this computer has, which choosing one
      // does. Never given up on while its sound is here.
      final waitsFor =
          readiness == TranscriberReadiness.unsupported && job.language == null
          ? (await language?.gap())?.chosen
          : null;
      _waits(job, ref, language: waitsFor);
      return;
    }
    final started = _now();
    try {
      // Words that never come are tried again, and in the end said to be
      // unwritten with Try again, rather than written forever.
      final longest = wordsTakeAtMost(meetingLengthOf(tracks));
      Future<TranscriptDraft?> words(File? file, String track) async =>
          file == null
          ? null
          : await transcriber
                .transcribe(audio: file, requestId: '${job.hash}-$track')
                .timeout(longest);
      final room = await words(tracks.room, 'room');
      final call = await words(tracks.call, 'call');
      _paced(_soundOf(tracks), _now().difference(started));
      final segments = meetingWords(
        room: room?.segments ?? const [],
        roomPieces: tracks.roomPieces,
        call: call?.segments ?? const [],
        callPieces: tracks.callPieces,
      );
      if (segments.isEmpty) {
        _update(
          job,
          (ref) => ref.copyWith(stage: MeetingNoteStage.nothingSaid),
        );
        _settled(job);
        return _finish(job);
      }
      final transcript = VoiceTranscript(
        lang: call?.lang ?? room?.lang ?? '',
        engine: (call ?? room)!.engine,
        at: _now().millisecondsSinceEpoch,
        segments: segments,
      );
      _update(
        job,
        (ref) => ref.copyWith(
          stage: MeetingNoteStage.outline,
          transcript: transcript,
          language: null,
          soundUntil: null,
        ),
      );
      final placed = _ref(job);
      if (placed != null) await _writeOutline(job, placed);
    } on TranscriberUnavailable catch (error) {
      if (!error.isTemporary) return _retry(job);
      _waits(job, ref);
    } on Exception {
      _retry(job);
    }
  }

  /// [job]'s note waits, with its sound, for the speech model or for
  /// [language] to be one this computer has, and says until when the sound
  /// is kept.
  void _waits(MeetingNoteJob job, NoteMeetingRef ref, {String? language}) {
    final keep = keepSound?.call();
    final until = keep == null ? null : ref.startedAt + keep.inMilliseconds;
    if (ref.stage != MeetingNoteStage.needsSpeech ||
        ref.language != language ||
        ref.soundUntil != until) {
      _update(
        job,
        (ref) => ref.copyWith(
          stage: MeetingNoteStage.needsSpeech,
          language: language,
          soundUntil: until,
        ),
      );
    }
    _settled(job);
  }

  Future<void> _writeOutline(MeetingNoteJob job, NoteMeetingRef ref) async {
    final transcript = ref.transcript;
    final ai = await _ai();
    if (transcript == null || ai == null) {
      _update(job, (ref) => ref.copyWith(stage: MeetingNoteStage.done));
      _settled(job);
      return _finish(job);
    }
    try {
      final outline =
          await MeetingOutliner(
            engine: ai.engine,
            model: ai.model,
            now: _now,
          ).outline(
            about: job.about,
            segments: transcript.segments,
            durationMs: ref.durationMs,
          );
      _update(
        job,
        (ref) => ref.copyWith(
          stage: MeetingNoteStage.done,
          outline: outline,
          outlineMissed: false,
        ),
      );
      _settled(job);
      _finish(job);
    } on AnswerOffline {
      // The words are there; the summary comes once the computer is back.
      _settled(job);
      _retry(job, offline: true);
    } on AnswerUnreachable {
      _retry(job);
    } on AnswerTooFast {
      _retry(job);
    } on AnswerFailure {
      // Pro ended, an account signed out: the words are there, and the
      // note is as complete as it can be without Kapy AI.
      _update(job, (ref) => ref.copyWith(stage: MeetingNoteStage.done));
      _settled(job);
      _finish(job);
    } on MeetingOutlineUnreadable {
      // The words stay, and the note offers Try again for the rest.
      _update(
        job,
        (ref) =>
            ref.copyWith(stage: MeetingNoteStage.done, outlineMissed: true),
      );
      _settled(job);
      _finish(job);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wakeup?.cancel();
    super.dispose();
  }
}
