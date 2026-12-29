import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/adts.dart';
import 'package:kapy_notes/audio/mp4_duration.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';

import 'fake_meeting_audio.dart';

/// Five seconds of a 440 Hz tone, AAC-LC, 16 kHz, mono, in ADTS: see
/// test/audio/adts_test.dart.
final _tone = File('test/fixtures/tone_5s.aac').readAsBytesSync();

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('meeting_folder');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  void put(
    MeetingFolder folder,
    MeetingTrack track,
    int index,
    List<int> bytes,
  ) => File(
    '${folder.path}/${track.segmentName(index)}',
  ).writeAsBytesSync(bytes);

  test(
    'pieces of a real recording join into one file as long as them all',
    () async {
      final whole = adtsWholeFrames(_tone)!;
      expect(whole.sampleRate, 16000);
      expect(whole.length, _tone.length);

      // Cut at a frame boundary near the middle.
      var cut = 0;
      while (cut < _tone.length ~/ 2) {
        cut +=
            ((_tone[cut + 3] & 3) << 11) |
            (_tone[cut + 4] << 3) |
            (_tone[cut + 5] >> 5);
      }
      final folder = await MeetingFolder.create(
        root,
        DateTime.utc(2026, 12, 26, 9),
      );
      put(folder, MeetingTrack.room, 1, _tone.sublist(0, cut));
      put(folder, MeetingTrack.room, 2, _tone.sublist(cut));
      await folder.notePiece(1, Duration.zero);
      await folder.notePiece(2, const Duration(seconds: 30));

      final tracks = (await folder.finish())!;
      expect(tracks.call, isNull);
      expect(tracks.startedAt, DateTime.utc(2026, 12, 26, 9));
      final ms = mp4DurationMs(tracks.room!.readAsBytesSync())!;
      final expected = whole.frames * 1024 * 1000 ~/ 16000;
      expect((ms - expected).abs(), lessThanOrEqualTo(1));
      expect(tracks.roomPieces, hasLength(2));
      expect(tracks.roomPieces[1].at, const Duration(seconds: 30));
      expect(
        (tracks.roomPieces[0].length + tracks.roomPieces[1].length)
            .inMilliseconds,
        closeTo(expected, 1),
      );
    },
  );

  test(
    'a piece cut off mid-frame gives its whole frames, and the next piece still counts',
    () async {
      final folder = await MeetingFolder.create(root, DateTime.utc(2026));
      final frame = adtsFrame('ROOM');
      put(folder, MeetingTrack.room, 1, [
        ...frame,
        ...frame,
        ...frame.sublist(0, 10),
      ]);
      put(folder, MeetingTrack.room, 2, [...frame]);
      final tracks = (await folder.finish())!;
      final frameLength = Duration(microseconds: 1024 * 1000000 ~/ 16000);
      expect(tracks.roomPieces.map((p) => p.length), [
        frameLength * 2,
        frameLength,
      ]);
    },
  );

  test('tracks filled unevenly each keep their own pieces: one the room gave '
      'no frame to, and a call piece shorter than its room piece', () async {
    final folder = await MeetingFolder.create(root, DateTime.utc(2026));
    final room = adtsFrame('ROOM');
    final call = adtsFrame('CALL');
    put(folder, MeetingTrack.room, 1, [for (var i = 0; i < 20; i++) ...room]);
    put(folder, MeetingTrack.room, 2, const []);
    put(folder, MeetingTrack.room, 3, [for (var i = 0; i < 20; i++) ...room]);
    put(folder, MeetingTrack.call, 1, [for (var j = 0; j < 10; j++) ...call]);
    for (final i in [2, 3]) {
      put(folder, MeetingTrack.call, i, [for (var j = 0; j < 20; j++) ...call]);
    }
    await folder.notePiece(1, Duration.zero);
    await folder.notePiece(2, const Duration(seconds: 10));
    await folder.notePiece(3, const Duration(seconds: 20));

    final tracks = (await folder.finish())!;
    for (final (file, pieces) in [
      (tracks.call!, tracks.callPieces),
      (tracks.room!, tracks.roomPieces),
    ]) {
      final sum = pieces.fold(Duration.zero, (sum, p) => sum + p.length);
      expect(
        mp4DurationMs(file.readAsBytesSync()),
        closeTo(sum.inMilliseconds, 1),
        reason: '${file.uri.pathSegments.last} is its pieces back to back',
      );
    }
    expect(tracks.roomPieces.map((p) => p.at), [
      Duration.zero,
      const Duration(seconds: 20),
    ]);
    expect(tracks.callPieces.map((p) => p.at), [
      Duration.zero,
      const Duration(seconds: 10),
      const Duration(seconds: 20),
    ]);
  });

  test(
    'a piece with no start noted follows the longer track\'s last',
    () async {
      final folder = await MeetingFolder.create(root, DateTime.utc(2026));
      final frame = Duration(microseconds: 1024 * 1000000 ~/ 16000);
      put(folder, MeetingTrack.room, 1, [
        for (var i = 0; i < 2; i++) ...adtsFrame('ROOM'),
      ]);
      put(folder, MeetingTrack.call, 1, [
        for (var i = 0; i < 5; i++) ...adtsFrame('CALL'),
      ]);
      put(folder, MeetingTrack.room, 2, adtsFrame('ROOM'));
      put(folder, MeetingTrack.call, 2, adtsFrame('CALL'));
      await folder.notePiece(1, Duration.zero);
      final tracks = (await folder.finish())!;
      expect(tracks.roomPieces.last.at, frame * 5);
      expect(tracks.callPieces.last.at, frame * 5);
    },
  );

  test(
    'pieces go in number order, and one without a start follows the last',
    () async {
      final folder = await MeetingFolder.create(root, DateTime.utc(2026));
      for (final i in [2, 10, 1]) {
        put(folder, MeetingTrack.room, i, [
          for (var n = 0; n < i; n++) ...adtsFrame('R$i'),
        ]);
      }
      await folder.notePiece(1, Duration.zero);
      await folder.notePiece(2, const Duration(seconds: 5));
      final tracks = (await folder.finish())!;
      final frame = Duration(microseconds: 1024 * 1000000 ~/ 16000);
      expect(tracks.roomPieces, [
        MeetingPiece(Duration.zero, frame),
        MeetingPiece(const Duration(seconds: 5), frame * 2),
        MeetingPiece(const Duration(seconds: 5) + frame * 2, frame * 10),
      ]);
    },
  );

  test('a piece holding no sound is left out', () async {
    final folder = await MeetingFolder.create(root, DateTime.utc(2026));
    put(folder, MeetingTrack.room, 1, Uint8List(100));
    put(folder, MeetingTrack.room, 2, adtsFrame('ROOM'));
    final tracks = (await folder.finish())!;
    expect(tracks.roomPieces, hasLength(1));
  });

  test('finishing twice gives the same tracks', () async {
    final folder = await MeetingFolder.create(root, DateTime.utc(2026));
    put(folder, MeetingTrack.room, 1, adtsFrame('ROOM'));
    put(folder, MeetingTrack.call, 1, adtsFrame('CALL'));
    final first = (await folder.finish())!;
    final again = (await MeetingFolder(folder.dir).finish())!;
    expect(again.room!.path, first.room!.path);
    expect(again.call!.path, first.call!.path);
    expect(again.roomPieces, first.roomPieces);
    expect(again.callPieces, first.callPieces);
  });

  test('only unfinished meeting folders are found', () async {
    final done = await MeetingFolder.create(root, DateTime.utc(2026, 1, 1));
    put(done, MeetingTrack.room, 1, adtsFrame('ROOM'));
    await done.finish();
    final open = await MeetingFolder.create(root, DateTime.utc(2026, 1, 2));
    await Directory('${root.path}/something-else').create();
    final found = await MeetingFolder.unfinishedIn(root);
    expect(found.map((f) => f.path), [open.path]);
    expect(
      await MeetingFolder.unfinishedIn(Directory('${root.path}/none')),
      isEmpty,
    );
  });

  test('a finished recording is unplaced until its note is on disk, and '
      'only those are found', () async {
    final ended = await MeetingFolder.create(root, DateTime.utc(2026, 1, 1));
    put(ended, MeetingTrack.room, 1, adtsFrame('ROOM'));
    await ended.finish();
    final placed = await MeetingFolder.create(root, DateTime.utc(2026, 1, 2));
    put(placed, MeetingTrack.room, 1, adtsFrame('ROOM'));
    await placed.finish();
    await placed.markPlaced();
    await MeetingFolder.create(root, DateTime.utc(2026, 1, 3));
    final older = Directory('${root.path}/20250101T000000-0badf00d')
      ..createSync();
    File('${older.path}/meeting.json').writeAsStringSync(
      '{"startedAt":"2025-01-01T00:00:00.000Z","pieces":{},"finished":true}',
    );

    expect(await ended.unplaced, isTrue);
    expect(await placed.unplaced, isFalse);
    expect(await MeetingFolder(older).unplaced, isFalse);
    final found = await MeetingFolder.unplacedIn(root);
    expect(found.map((f) => f.path), [ended.path]);

    await MeetingFolder(ended.dir).finish();
    expect(
      await ended.unplaced,
      isTrue,
      reason: 'finishing again changes nothing',
    );
    await ended.markPlaced();
    expect(await MeetingFolder.unplacedIn(root), isEmpty);
    expect(
      await MeetingFolder.unplacedIn(Directory('${root.path}/none')),
      isEmpty,
    );
  });

  test('delete removes the folder and every piece in it', () async {
    final folder = await MeetingFolder.create(root, DateTime.utc(2026));
    put(folder, MeetingTrack.room, 1, adtsFrame('ROOM'));
    put(folder, MeetingTrack.call, 1, adtsFrame('CALL'));
    await folder.delete();
    expect(root.listSync(recursive: true), isEmpty);
  });

  group('sweepSound', () {
    final now = DateTime.utc(2026, 12, 28, 12);

    Future<MeetingFolder> recorded(DateTime at) async {
      final folder = await MeetingFolder.create(root, at);
      put(folder, MeetingTrack.call, 1, _tone);
      put(folder, MeetingTrack.room, 1, _tone);
      await folder.finish();
      return folder;
    }

    test('removes the sound of recordings older than the keep, and only '
        'the sound', () async {
      final old = await recorded(now.subtract(const Duration(days: 31)));
      final recent = await recorded(now.subtract(const Duration(days: 29)));

      expect(
        await MeetingFolder.sweepSound(
          root,
          const Duration(days: 30),
          now: now,
        ),
        1,
      );
      expect(File('${old.path}/call.m4a').existsSync(), isFalse);
      expect(File('${old.path}/room.m4a').existsSync(), isFalse);
      final kept = await old.finish();
      expect(kept!.call, isNull);
      expect(kept.room, isNull);
      expect(kept.callPieces, isNotEmpty);
      expect(File('${recent.path}/call.m4a').existsSync(), isTrue);
      expect(File('${recent.path}/room.m4a').existsSync(), isTrue);

      // Swept once is swept.
      expect(
        await MeetingFolder.sweepSound(
          root,
          const Duration(days: 30),
          now: now,
        ),
        0,
      );
    });

    test('keeping always removes nothing', () async {
      final old = await recorded(now.subtract(const Duration(days: 400)));
      expect(await MeetingFolder.sweepSound(root, null, now: now), 0);
      expect(File('${old.path}/call.m4a').existsSync(), isTrue);
    });

    test('leaves unfinished recordings for recover', () async {
      final folder = await MeetingFolder.create(
        root,
        now.subtract(const Duration(days: 60)),
      );
      put(folder, MeetingTrack.room, 1, _tone);
      expect(
        await MeetingFolder.sweepSound(root, const Duration(days: 7), now: now),
        0,
      );
      expect(await folder.unfinished, isTrue);
      expect(
        File('${folder.path}/${MeetingTrack.room.segmentName(1)}').existsSync(),
        isTrue,
      );
    });

    test(
      'a missing root, or a folder that isn\'t a meeting, is fine',
      () async {
        expect(
          await MeetingFolder.sweepSound(
            Directory('${root.path}/none'),
            const Duration(days: 7),
            now: now,
          ),
          0,
        );
        Directory('${root.path}/stray').createSync();
        File('${root.path}/stray/meeting.json').writeAsStringSync('{');
        expect(
          await MeetingFolder.sweepSound(
            root,
            const Duration(days: 7),
            now: now,
          ),
          0,
        );
      },
    );
  });

  // KAP-1009: a recording goes with its note, when the note leaves
  // Recently deleted.
  group('sweepUnowned', () {
    String nameOf(MeetingFolder folder) =>
        Directory(folder.path).uri.pathSegments.lastWhere((s) => s.isNotEmpty);

    Future<MeetingFolder> recorded() async {
      final folder = await MeetingFolder.create(root, DateTime.utc(2026, 12));
      put(folder, MeetingTrack.call, 1, _tone);
      put(folder, MeetingTrack.room, 1, _tone);
      await folder.finish();
      return folder;
    }

    final later = DateTime.now().add(const Duration(hours: 1));

    test('removes the recordings no note holds, and only those', () async {
      final held = await recorded();
      final gone = await recorded();
      expect(MeetingFolder.name.hasMatch(nameOf(gone)), isTrue);

      expect(
        await MeetingFolder.sweepUnowned(
          root,
          owned: {nameOf(held)},
          now: later,
        ),
        1,
      );
      expect(Directory(gone.path).existsSync(), isFalse);
      expect(File('${held.path}/call.m4a').existsSync(), isTrue);
      expect(File('${held.path}/room.m4a').existsSync(), isTrue);
    });

    test('leaves a recording still being made, or just written, which may '
        'not be in its note yet', () async {
      final recording = await MeetingFolder.create(root, DateTime.utc(2026));
      put(recording, MeetingTrack.room, 1, _tone);
      final finished = await recorded();

      expect(
        await MeetingFolder.sweepUnowned(
          root,
          owned: const {},
          now: DateTime.now(),
        ),
        0,
      );
      expect(Directory(finished.path).existsSync(), isTrue);
      expect(
        await MeetingFolder.sweepUnowned(root, owned: const {}, now: later),
        1,
      );
      expect(Directory(finished.path).existsSync(), isFalse);
      expect(await recording.unfinished, isTrue);
    });

    test('a recording whose note was deleted for good goes at once, but '
        'one still being made stays, released or not', () async {
      final recording = await MeetingFolder.create(root, DateTime.utc(2026));
      put(recording, MeetingTrack.room, 1, _tone);
      final finished = await recorded();
      final other = await recorded();

      expect(
        await MeetingFolder.sweepUnowned(
          root,
          owned: const {},
          released: {nameOf(finished), nameOf(recording)},
          now: DateTime.now(),
        ),
        1,
      );
      expect(Directory(finished.path).existsSync(), isFalse);
      expect(await recording.unfinished, isTrue);
      expect(
        Directory(other.path).existsSync(),
        isTrue,
        reason: 'not released: it keeps its half hour',
      );
    });

    test('a missing root, or a folder it didn\'t name, is left', () async {
      expect(
        await MeetingFolder.sweepUnowned(
          Directory('${root.path}/none'),
          owned: const {},
          now: later,
        ),
        0,
      );
      Directory('${root.path}/stray').createSync();
      File('${root.path}/stray/meeting.json').writeAsStringSync('{}');
      File('${root.path}/20261228T120000-0000abcd').writeAsStringSync('');
      expect(
        await MeetingFolder.sweepUnowned(root, owned: const {}, now: later),
        0,
      );
      expect(Directory('${root.path}/stray').existsSync(), isTrue);
    });
  });

  test('piece names', () {
    expect(MeetingTrack.call.segmentName(1), 'call-001.aac');
    expect(MeetingTrack.room.segmentName(12), 'room-012.aac');
  });
}
