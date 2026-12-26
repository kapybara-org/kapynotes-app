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
      expect(tracks.pieces, hasLength(2));
      expect(tracks.pieces[1].at, const Duration(seconds: 30));
      expect(
        (tracks.pieces[0].length + tracks.pieces[1].length).inMilliseconds,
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
      expect(tracks.pieces.map((p) => p.length), [
        frameLength * 2,
        frameLength,
      ]);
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
      expect(tracks.pieces, [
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
    expect(tracks.pieces, hasLength(1));
  });

  test('finishing twice gives the same tracks', () async {
    final folder = await MeetingFolder.create(root, DateTime.utc(2026));
    put(folder, MeetingTrack.room, 1, adtsFrame('ROOM'));
    put(folder, MeetingTrack.call, 1, adtsFrame('CALL'));
    final first = (await folder.finish())!;
    final again = (await MeetingFolder(folder.dir).finish())!;
    expect(again.room!.path, first.room!.path);
    expect(again.call!.path, first.call!.path);
    expect(again.pieces, first.pieces);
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

  test('delete removes the folder and every piece in it', () async {
    final folder = await MeetingFolder.create(root, DateTime.utc(2026));
    put(folder, MeetingTrack.room, 1, adtsFrame('ROOM'));
    put(folder, MeetingTrack.call, 1, adtsFrame('CALL'));
    await folder.delete();
    expect(root.listSync(recursive: true), isEmpty);
  });

  test('piece names', () {
    expect(MeetingTrack.call.segmentName(1), 'call-001.aac');
    expect(MeetingTrack.room.segmentName(12), 'room-012.aac');
  });
}
