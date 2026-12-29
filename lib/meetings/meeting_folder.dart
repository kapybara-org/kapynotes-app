import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../audio/adts.dart';
import 'meeting_audio.dart';

/// One stretch of a meeting that was recorded: from [at] after the start,
/// for [length]. The time between one piece and the next was off the
/// record, or the computer was asleep.
class MeetingPiece {
  const MeetingPiece(this.at, this.length);
  final Duration at;
  final Duration length;

  @override
  bool operator ==(Object other) =>
      other is MeetingPiece && other.at == at && other.length == length;

  @override
  int get hashCode => Object.hash(at, length);

  @override
  String toString() => 'MeetingPiece($at, $length)';
}

/// A finished meeting recording.
class MeetingTracks {
  const MeetingTracks({
    required this.folder,
    required this.startedAt,
    required this.call,
    required this.room,
    required this.callPieces,
    required this.roomPieces,
    this.stoppedQuiet = false,
  });

  final Directory folder;
  final DateTime startedAt;

  /// Everything the computer played but Kapy Notes, as MPEG-4 AAC. Null when
  /// only the room was heard.
  final File? call;

  /// The microphone. Null when it gave nothing, which happens only with a
  /// call track and no microphone frames at all.
  final File? room;

  /// [call]'s audio is these pieces back to back.
  ///
  /// Each track has its own list: a recorder keeps both tracks of a piece
  /// the same length, the Mac's by filling a gap with silence, but a track
  /// can still lack a piece the other has, or end a frame short.
  final List<MeetingPiece> callPieces;

  /// [room]'s audio is these pieces back to back.
  final List<MeetingPiece> roomPieces;

  /// It stopped by itself: nobody was heard for a long while and nobody
  /// said they were still in the call.
  final bool stoppedQuiet;
}

/// Writes [bytes] to [file] in full, or throws with the file absent or
/// partial. A full disk is the failure that matters.
typedef MeetingFileWriter = Future<void> Function(File file, Uint8List bytes);

Future<void> _writeFlushed(File file, Uint8List bytes) =>
    file.writeAsBytes(bytes, flush: true);

/// One meeting's recording on disk, kept outside every note until it is
/// finished.
///
/// The recorder writes each track in pieces, `call-001.aac`, `room-001.aac`
/// and on, a new one at every pause, sleep and change of sound device, as
/// ADTS: a quit, a crash or a full disk leaves each piece readable up to its
/// last whole frame. `meeting.json` says when the recording started and when
/// each piece did, and whether the pieces have been joined yet, so a
/// recording the app never got to finish is finished on the next launch.
class MeetingFolder {
  MeetingFolder(this.dir, {MeetingFileWriter? write})
    : _write = write ?? _writeFlushed;

  final Directory dir;
  final MeetingFileWriter _write;

  static const manifestName = 'meeting.json';

  File get _manifest => File('${dir.path}/$manifestName');

  String get path => dir.path;

  /// A new, empty folder under [root], named for [startedAt] so the folders
  /// sort by when they were recorded.
  static Future<MeetingFolder> create(
    Directory root,
    DateTime startedAt, {
    MeetingFileWriter? write,
  }) async {
    final stamp = startedAt
        .toUtc()
        .toIso8601String()
        .replaceAll(RegExp(r'[^0-9T]'), '')
        .substring(0, 15);
    final suffix = Random().nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}$stamp-$suffix',
    );
    await dir.create(recursive: true);
    final folder = MeetingFolder(dir, write: write);
    await folder._save({
      'startedAt': startedAt.toUtc().toIso8601String(),
      'pieces': <String, int>{},
      'finished': false,
    });
    return folder;
  }

  /// Notes that piece [index] began [at] after the start.
  Future<void> notePiece(int index, Duration at) async {
    final manifest = await _read();
    if (manifest == null) return;
    (manifest['pieces'] as Map<String, dynamic>)['$index'] = at.inMilliseconds;
    await _save(manifest);
  }

  /// Notes that the recording stopped by itself after a long quiet, for
  /// its note to say so: [MeetingTracks.stoppedQuiet].
  Future<void> noteStoppedQuiet() async {
    final manifest = await _read();
    if (manifest == null) return;
    manifest['stoppedQuiet'] = true;
    await _save(manifest);
  }

  /// How many days the sound was kept before [sweepSound] deleted it, or
  /// null while it is here.
  Future<int?> get soundKeptDays async =>
      switch ((await _read())?['soundKeptDays']) {
        final int days => days,
        _ => null,
      };

  /// Whether the pieces still wait to be joined.
  Future<bool> get unfinished async => (await _read())?['finished'] == false;

  /// Whether the recording is finished and not yet in a note on disk: a
  /// crash or a quit in the moment after it ended left it with none, and
  /// the next launch gives it one ([unplacedIn]). One finished before this
  /// was noted counts as placed.
  Future<bool> get unplaced async => _unplaced(await _read());

  static bool _unplaced(Map<String, dynamic>? manifest) =>
      manifest?['finished'] == true && manifest?['placed'] == false;

  /// Notes that the recording's note, with it in, is on disk.
  Future<void> markPlaced() async {
    final manifest = await _read();
    if (!_unplaced(manifest)) return;
    await _save(manifest!..['placed'] = true);
  }

  /// Notes the note the recording is going into, before that note is on
  /// disk: one deleted later, before [markPlaced] was reached, stays
  /// deleted.
  Future<void> goingInto(String noteId) async {
    final manifest = await _read();
    if (!_unplaced(manifest)) return;
    await _save(manifest!..['note'] = noteId);
  }

  /// The note [goingInto] named, while the recording is [unplaced].
  Future<String?> get goingIntoNote async => switch (await _read()) {
    final Map<String, dynamic> manifest when _unplaced(manifest) =>
      switch (manifest['note']) {
        final String id => id,
        _ => null,
      },
    _ => null,
  };

  /// Counts a launch's try at giving an [unplaced] recording its note, and
  /// answers how many launches tried before, each gone before it could.
  Future<int> tryPlacing() async {
    final manifest = await _read();
    if (!_unplaced(manifest)) return 0;
    final before = switch (manifest!['placeTries']) {
      final int tries => tries,
      _ => 0,
    };
    await _save(manifest..['placeTries'] = before + 1);
    return before;
  }

  /// Joins each track's pieces into one MPEG-4 file, `call.m4a` and
  /// `room.m4a`, and removes the pieces.
  ///
  /// Each piece contributes its whole frames only, so one cut short by a quit
  /// costs only the frame being written. The pieces go only once both files
  /// are written in full: a disk too full to hold them throws, with the
  /// pieces as they were and nothing half-written left, to be finished on a
  /// later launch.
  ///
  /// Null, with the folder gone, when neither track holds any sound.
  Future<MeetingTracks?> finish() async {
    final manifest = await _read();
    if (manifest == null) return null;
    final startedAt = DateTime.parse(manifest['startedAt'] as String);
    if (manifest['finished'] == true) return _tracks(manifest, startedAt);

    final paths = {
      for (final track in MeetingTrack.values) track: _pieceFiles(track),
    };
    final joined = await _joinAll(paths);
    final room = joined[MeetingTrack.room];
    final call = joined[MeetingTrack.call];
    if (room == null && call == null) {
      await delete();
      return null;
    }

    final starts = {
      for (final MapEntry(:key, :value)
          in (manifest['pieces'] as Map<String, dynamic>).entries)
        int.parse(key): Duration(milliseconds: value as int),
    };
    // Where each piece starts: as noted, or else where the one before ended
    // on whichever track was longer.
    final indices = {...?room?.lengths.keys, ...?call?.lengths.keys}.toList()
      ..sort();
    final at = <int, Duration>{};
    var end = Duration.zero;
    for (final index in indices) {
      final start = at[index] = starts[index] ?? end;
      final longest = [
        room?.lengths[index] ?? Duration.zero,
        call?.lengths[index] ?? Duration.zero,
      ].reduce((a, b) => a > b ? a : b);
      end = start + longest;
    }
    List<List<int>> pieces(_Joined? track) => [
      for (final MapEntry(key: index, value: length)
          in track?.lengths.entries ?? const <MapEntry<int, Duration>>[])
        [at[index]!.inMilliseconds, length.inMicroseconds],
    ];

    final written = <File>[];
    try {
      for (final MapEntry(key: track, value: audio) in joined.entries) {
        if (audio == null) continue;
        final file = File('${dir.path}/${track.name}.m4a');
        written.add(file);
        await _write(file, audio.mp4);
      }
    } catch (_) {
      for (final file in written) {
        if (await file.exists()) await file.delete();
      }
      rethrow;
    }

    manifest
      ..['finished'] = true
      ..['placed'] = false
      ..['tracks'] = [for (final f in written) f.uri.pathSegments.last]
      ..['pieceList'] = {
        MeetingTrack.call.name: pieces(call),
        MeetingTrack.room.name: pieces(room),
      };
    await _save(manifest);
    for (final files in paths.values) {
      for (final path in files.values) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
    }
    return _tracks(manifest, startedAt);
  }

  /// Removes the folder and everything in it.
  Future<void> delete() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Beside the folder, outside it: says the person threw the recording
  /// away, for what of it couldn't be removed then.
  File get _thrownAway => File('${dir.path}$_thrownAwayEnd');

  static const _thrownAwayEnd = '.thrown-away';

  /// Removes a recording the person threw away. What a held file or a full
  /// disk keeps here is marked, beside the folder, never to be finished
  /// ([unfinishedIn]) and to go at a later start ([sweepThrownAway]).
  Future<void> throwAway() async {
    try {
      await _thrownAway.create();
    } on FileSystemException {
      // Removing it all now is enough.
    }
    await delete();
    if (await _thrownAway.exists()) await _thrownAway.delete();
  }

  /// Removes what is left of the recordings thrown away under [root] that
  /// couldn't be removed then, each as soon as nothing holds it.
  static Future<void> sweepThrownAway(Directory root) async {
    if (!await root.exists()) return;
    await for (final entry in root.list()) {
      if (entry is! File || !entry.path.endsWith(_thrownAwayEnd)) continue;
      final dir = Directory(
        entry.path.substring(0, entry.path.length - _thrownAwayEnd.length),
      );
      try {
        await MeetingFolder(dir).throwAway();
      } on FileSystemException {
        continue;
      }
    }
  }

  /// Every folder under [root] holding a recording not yet finished, and
  /// not thrown away.
  static Future<List<MeetingFolder>> unfinishedIn(Directory root) async {
    if (!await root.exists()) return const [];
    final found = <MeetingFolder>[];
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      final folder = MeetingFolder(entry);
      if (await folder._thrownAway.exists()) continue;
      if (await folder.unfinished) found.add(folder);
    }
    found.sort((a, b) => a.path.compareTo(b.path));
    return found;
  }

  /// Every folder under [root] holding a finished recording no note on disk
  /// has yet ([unplaced]), and not thrown away, oldest first.
  static Future<List<MeetingFolder>> unplacedIn(Directory root) async {
    if (!await root.exists()) return const [];
    final found = <MeetingFolder>[];
    await for (final entry in root.list()) {
      if (entry is! Directory ||
          !name.hasMatch(
            entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
          )) {
        continue;
      }
      final folder = MeetingFolder(entry);
      if (await folder._thrownAway.exists()) continue;
      if (await folder.unplaced) found.add(folder);
    }
    found.sort((a, b) => a.path.compareTo(b.path));
    return found;
  }

  /// Removes the sound of every finished recording under [root] that
  /// started more than [keep] before [now], keeping its folder and what it
  /// says of the pieces, for the notes and the words stay. Null [keep] keeps
  /// every sound. Unfinished recordings are left for
  /// [MeetingRecorder.recover], and a folder that can't be read is left as
  /// it is. A recording still waiting to be written down goes too, as the
  /// setting says: its note says until when, and then that it went
  /// ([MeetingFolder.soundKeptDays]). Answers how many recordings lost
  /// their sound.
  static Future<int> sweepSound(
    Directory root,
    Duration? keep, {
    required DateTime now,
  }) async {
    if (keep == null || !await root.exists()) return 0;
    final before = now.subtract(keep);
    var swept = 0;
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      final folder = MeetingFolder(entry);
      final manifest = await folder._read();
      if (manifest == null || manifest['finished'] != true) continue;
      final started = DateTime.tryParse('${manifest['startedAt']}');
      final names = manifest['tracks'];
      if (started == null || !started.isBefore(before)) continue;
      if (names is! List || names.isEmpty) continue;
      try {
        for (final name in names) {
          final file = File('${entry.path}/$name');
          if (await file.exists()) await file.delete();
        }
        manifest
          ..['tracks'] = <String>[]
          ..['soundKeptDays'] = keep.inDays;
        await folder._save(manifest);
        swept++;
      } on FileSystemException {
        continue;
      }
    }
    return swept;
  }

  /// How [create] names a recording's folder.
  static final RegExp name = RegExp(r'^\d{8}T\d{6}-[0-9a-f]{8}$');

  /// Removes every recording under [root] no note holds any more: its
  /// folder is not in [owned], by name. A recording is its note's, so it
  /// goes when the note leaves Recently deleted, from this computer or
  /// another, and not before: a note in Recently deleted still holds it, and
  /// Restore brings both back. Left as they are: a recording not finished,
  /// one written to in the last [settled], which may not be in its note yet,
  /// unless it is [released] (its note was deleted for good, so it was in
  /// one), and anything not named as [create] names a folder. Answers how
  /// many went.
  static Future<int> sweepUnowned(
    Directory root, {
    required Set<String> owned,
    required DateTime now,
    Set<String> released = const {},
    Duration settled = const Duration(minutes: 30),
  }) async {
    if (!await root.exists()) return 0;
    var swept = 0;
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      final folderName = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (!name.hasMatch(folderName) || owned.contains(folderName)) continue;
      try {
        final folder = MeetingFolder(entry);
        if (await folder.unfinished) continue;
        var latest = (await entry.stat()).modified;
        await for (final file in entry.list()) {
          final modified = (await file.stat()).modified;
          if (modified.isAfter(latest)) latest = modified;
        }
        if (!released.contains(folderName) &&
            now.difference(latest) < settled) {
          continue;
        }
        await folder.delete();
        swept++;
      } on FileSystemException {
        continue;
      }
    }
    return swept;
  }

  MeetingTracks _tracks(Map<String, dynamic> manifest, DateTime startedAt) {
    final names = (manifest['tracks'] as List).cast<String>();
    File? file(MeetingTrack track) => names.contains('${track.name}.m4a')
        ? File('${dir.path}/${track.name}.m4a')
        : null;
    final lists = manifest['pieceList'] as Map<String, dynamic>;
    List<MeetingPiece> pieces(MeetingTrack track) => [
      for (final p in (lists[track.name] as List).cast<List>())
        MeetingPiece(
          Duration(milliseconds: p[0] as int),
          Duration(microseconds: p[1] as int),
        ),
    ];
    return MeetingTracks(
      folder: dir,
      startedAt: startedAt,
      call: file(MeetingTrack.call),
      room: file(MeetingTrack.room),
      callPieces: pieces(MeetingTrack.call),
      roomPieces: pieces(MeetingTrack.room),
      stoppedQuiet: manifest['stoppedQuiet'] == true,
    );
  }

  /// [track]'s pieces by number.
  Map<int, String> _pieceFiles(MeetingTrack track) {
    final pattern = RegExp('^${track.name}-(\\d+)\\.aac\$');
    final files = <int, String>{};
    if (!dir.existsSync()) return files;
    for (final entry in dir.listSync()) {
      final match = pattern.firstMatch(entry.uri.pathSegments.last);
      if (entry is File && match != null) {
        files[int.parse(match.group(1)!)] = entry.path;
      }
    }
    return files;
  }

  Future<Map<String, dynamic>?> _read() async {
    try {
      return jsonDecode(await _whileHeld(_manifest, _manifest.readAsString))
          as Map<String, dynamic>;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Written beside and renamed over, so a quit mid-write leaves the old one.
  Future<void> _save(Map<String, dynamic> manifest) async {
    final next = File('${_manifest.path}.next');
    await next.writeAsString(jsonEncode(manifest), flush: true);
    await _whileHeld(next, () => next.rename(_manifest.path));
  }

  /// Windows won't open or replace a file while another handle has it for
  /// that moment, as when the manifest is read while it's saved: tried again
  /// for a little while.
  static Future<T> _whileHeld<T>(File file, Future<T> Function() io) async {
    for (var tries = 1; ; tries++) {
      try {
        return await io();
      } on FileSystemException {
        if (!Platform.isWindows || tries == 10 || !await file.exists()) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  }
}

/// A track's pieces joined, and how long each piece is.
class _Joined {
  _Joined(this.mp4, this.lengths);
  final Uint8List mp4;
  final Map<int, Duration> lengths;
}

/// Off the main isolate, from a function of its own so the closure sent
/// holds nothing but the paths: an hour is about 20 MB a track to walk.
Future<Map<MeetingTrack, _Joined?>> _joinAll(
  Map<MeetingTrack, Map<int, String>> paths,
) => Isolate.run(
  () => {for (final MapEntry(:key, :value) in paths.entries) key: _join(value)},
);

/// Reads [pieces] in order and rewraps their whole frames as one MPEG-4
/// file. Null when none holds a whole frame.
_Joined? _join(Map<int, String> pieces) {
  final adts = BytesBuilder(copy: false);
  final lengths = <int, Duration>{};
  for (final index in pieces.keys.toList()..sort()) {
    final bytes = File(pieces[index]!).readAsBytesSync();
    final whole = adtsWholeFrames(bytes);
    if (whole == null) continue;
    adts.add(Uint8List.sublistView(bytes, 0, whole.length));
    lengths[index] = Duration(
      microseconds: whole.frames * 1024 * 1000000 ~/ whole.sampleRate,
    );
  }
  final mp4 = mp4FromAdts(adts.takeBytes());
  return mp4 == null ? null : _Joined(mp4, lengths);
}
