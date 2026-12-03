import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/ai/file_words.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/speech/transcriber.dart';

import 'ai_fakes.dart';

class FakeNative implements MediaNative {
  final calls = <String>[];
  List<Uint8List> stills = [];
  bool audio = true;
  String? pdf;

  @override
  Future<List<Uint8List>> videoFrames(
    String path,
    List<double> fractions,
    int maxSide,
  ) async {
    calls.add('frames ${fractions.length}@$maxSide');
    return stills.take(fractions.length).toList();
  }

  @override
  Future<bool> videoAudio(String path, String outPath) async {
    calls.add('audio');
    if (audio) await File(outPath).writeAsBytes([1, 2, 3]);
    return audio;
  }

  @override
  Future<String?> pdfText(String path, int maxChars) async {
    calls.add('pdf $maxChars');
    return pdf;
  }
}

class FakeTranscriber implements Transcriber {
  int asked = 0;
  TranscriberReadiness state = TranscriberReadiness.ready;

  @override
  Future<TranscriberReadiness> readiness() async => state;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) async {
    asked++;
    return const TranscriptDraft(
      engine: 'test',
      lang: 'en',
      segments: [
        TranscriptSegment(s: 0, e: 900, t: 'Meet at the harbour'),
        TranscriptSegment(s: 700000, e: 701000, t: 'past ten minutes'),
      ],
    );
  }
}

Uint8List png(int width, int height) => img.encodePng(
  img.Image(width: width, height: height)..clear(img.ColorRgb8(200, 30, 30)),
);

Uint8List jpeg(int side) =>
    img.encodeJpg(img.Image(width: side, height: side), quality: 80);

final Uint8List key = Uint8List(32);

void main() {
  late Directory temp;
  late BlobStore blobs;
  late FakeNative native;
  late FakeTranscriber transcriber;
  late NoteMediaReader reader;
  var pdfPages = <Uint8List>[];

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('note-media-');
    blobs = BlobStore(directory: Directory('${temp.path}/blobs'));
    native = FakeNative();
    transcriber = FakeTranscriber();
    pdfPages = [];
    reader = NoteMediaReader(
      blobs: blobs,
      native: native,
      cache: () async => Directory('${temp.path}/cache'),
      transcriber: () => transcriber,
      pdfPages: (pdf, pages) async => pdfPages.take(pages).toList(),
    );
  });

  tearDown(() => temp.delete(recursive: true));

  Future<NoteImageRef> picture(int offset, {int side = 1600}) async =>
      NoteImageRef(
        offset: offset,
        hash: await blobs.put(png(side, side ~/ 2), extension: 'png'),
        key: key,
        mime: 'image/png',
        width: side,
        height: side ~/ 2,
        bytes: 1,
      );

  Future<NoteFileRef> file(int offset, String name, List<int> bytes) async {
    final dot = name.lastIndexOf('.');
    return NoteFileRef(
      offset: offset,
      hash: await blobs.put(
        Uint8List.fromList(bytes),
        extension: name.substring(dot),
      ),
      key: key,
      mime: name.endsWith('.png') ? 'image/png' : 'application/octet-stream',
      bytes: bytes.length,
      name: name,
    );
  }

  Note note(
    String id,
    String title,
    List<NoteAttachmentRef> refs, {
    NoteDrawing? drawing,
  }) => Note(
    id: id,
    body: '$title\n${NoteAttachmentRef.placeholder * refs.length}',
    attachments: [
      for (final (i, ref) in refs.indexed)
        ref.copyWith(offset: title.length + 1 + i),
    ],
    drawing: drawing,
    createdAt: testNow,
    updatedAt: testNow,
  );

  Future<NotesStore> store(List<Note> notes) =>
      notesWith([for (final note in notes) note.toJson()]);

  ReadNote read(Note note) => ReadNote(
    id: note.id,
    title: note.title,
    text: note.title,
    edited: note.updatedAt,
  );

  Future<GatheredMedia> gather(
    List<Note> notes, {
    bool pictures = true,
    RetrievalBudget budget = RetrievalBudget.cloud,
  }) async => reader.gather(
    notes: [for (final note in notes) read(note)],
    store: await store(notes),
    budget: budget,
    pictures: pictures,
  );

  testWidgets('a picture goes as a JPEG within the size and weight caps', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final trip = note('a', 'Trip', [await picture(5, side: 2400)]);
      final media = await gather([trip]);

      expect(media.images, hasLength(1));
      final sent = img.decodeJpg(media.images.single.jpeg)!;
      expect(sent.width, NoteMediaCaps.pictureSide);
      expect(sent.height, NoteMediaCaps.pictureSide ~/ 2);
      expect(
        media.images.single.jpeg.length,
        lessThanOrEqualTo(NoteMediaCaps.pictureBytes),
      );
      expect(media.images.single.kind, KapyMediaKind.picture);
      expect(media.images.single.note, 0);
      expect(media.read['a'], const KapyMediaRead(pictures: 1));
      expect(media.leftOut, isEmpty);
    });
  });

  testWidgets('8 pictures at most, 4 from a note, the rest said left out', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final first = note('a', 'Many', [
        for (var i = 0; i < 6; i++) await picture(5 + i, side: 64),
      ]);
      final second = note('b', 'More', [
        for (var i = 0; i < 6; i++) await picture(5 + i, side: 64),
      ]);
      final media = await gather([first, second]);

      expect(media.images, hasLength(NoteMediaCaps.pictures));
      expect(media.images.where((image) => image.note == 0), hasLength(4));
      expect(media.leftOut, [
        'Left out 4 pictures. Kapy AI looks at up to 8 in one answer.',
      ]);
    });
  });

  testWidgets('a model that reads words alone gets the words and is told', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final trip = note('a', 'Trip', [
        await picture(5, side: 64),
        await file(6, 'plan.txt', 'Ferry at nine'.codeUnits),
      ]);
      final media = await gather([trip], pictures: false);

      expect(media.images, isEmpty);
      expect(media.notes.single.text, contains('[File "plan.txt"]'));
      expect(media.notes.single.text, contains('Ferry at nine'));
      expect(media.leftOut, [
        "Pictures aren't read here. Kapy AI Cloud can look at them.",
      ]);
      expect(media.read['a']!.pictures, 0);
    });
  });

  testWidgets('a note the question did not read sends nothing', (tester) async {
    await tester.runAsync(() async {
      final shown = note('a', 'Shown', []);
      final hidden = note('h', 'Hidden', [await picture(7, side: 64)]);
      final media = await reader.gather(
        notes: [read(shown)],
        store: await store([shown, hidden]),
        budget: RetrievalBudget.cloud,
        pictures: true,
      );

      expect(media.images, isEmpty);
      expect(media.read, isEmpty);
    });
  });

  testWidgets('a voice note with no words yet is said left out', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final memo = note('a', 'Memo', [
        NoteVoiceRef(
          offset: 5,
          hash: 'voice',
          key: key,
          mime: 'audio/mp4',
          bytes: 1,
          durationMs: 4000,
        ),
      ]);
      final media = await gather([memo]);

      expect(media.leftOut, [
        "Left out 1 voice note that isn't written out yet.",
      ]);
    });
  });

  testWidgets('a video goes as its first ten minutes written out and four '
      'stills, written out once', (tester) async {
    await tester.runAsync(() async {
      native.stills = [for (var i = 0; i < 4; i++) jpeg(32)];
      final video = NoteVideoRef(
        offset: 5,
        hash: await blobs.put(Uint8List.fromList([0, 1]), extension: '.mp4'),
        key: key,
        mime: 'video/mp4',
        bytes: 2,
        width: 1280,
        height: 720,
        durationMs: 120000,
      );
      final clip = note('a', 'Harbour', [video]);
      final media = await gather([clip]);

      expect(native.calls, ['audio', 'frames 4@768']);
      expect(media.images.map((image) => image.kind), [
        for (var i = 0; i < 4; i++) KapyMediaKind.video,
      ]);
      expect(media.notes.single.text, contains('Meet at the harbour'));
      expect(media.notes.single.text, isNot(contains('past ten minutes')));
      expect(media.read['a'], const KapyMediaRead(videos: 1));

      await gather([clip]);
      expect(transcriber.asked, 1, reason: 'the words are kept by hash');
      expect(reader.wordsFor(clip), contains('Meet at the harbour'));
    });
  });

  testWidgets('a video this device cannot write out goes as stills, and '
      'says so', (tester) async {
    await tester.runAsync(() async {
      transcriber.state = TranscriberReadiness.needsDownload;
      native.stills = [jpeg(32), jpeg(32)];
      final clip = note('a', 'Short', [
        NoteVideoRef(
          offset: 5,
          hash: await blobs.put(Uint8List.fromList([2]), extension: '.mp4'),
          key: key,
          mime: 'video/mp4',
          bytes: 1,
          width: 10,
          height: 10,
          durationMs: 4000,
        ),
      ]);
      final media = await gather([clip]);

      expect(native.calls, ['frames 2@768']);
      expect(media.images, hasLength(2));
      expect(media.leftOut, [
        "Left out the sound in 1 video. It can't be written out on this "
            'device yet.',
      ]);
    });
  });

  testWidgets('a PDF goes as its text, or as its first pages when it has '
      'none', (tester) async {
    await tester.runAsync(() async {
      native.pdf = 'Visa number 12';
      final typed = note('a', 'Visa', [
        await file(5, 'visa.pdf', [1]),
      ]);
      final words = await gather([typed]);
      expect(words.notes.single.text, contains('Visa number 12'));
      expect(words.images, isEmpty);

      native.pdf = null;
      pdfPages = [png(800, 1100), png(800, 1100), png(800, 1100)];
      final scan = note('b', 'Scan', [
        await file(5, 'scan.pdf', [2]),
      ]);
      final pages = await gather([scan]);
      expect(pages.images, hasLength(NoteMediaCaps.pdfPages));
      expect(pages.images.first.kind, KapyMediaKind.file);
      expect(
        img.decodeJpg(pages.images.first.jpeg)!.height,
        NoteMediaCaps.stillSide,
      );
      expect(pages.read['b']!.files, hasLength(1));
    });
  });

  testWidgets('a file nothing can read is named and said left out', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final zip = note('a', 'Box', [
        await file(5, 'box.zip', [1, 2]),
      ]);
      final media = await gather([zip]);

      expect(media.notes.single.text, contains('[File "box.zip"]'));
      expect(media.leftOut, ["Left out 1 file or picture Kapy AI can't read."]);
    });
  });

  testWidgets('an oversized log is read from its start, and a picture too '
      'big to load is left out unread', (tester) async {
    await tester.runAsync(() async {
      final log = await file(
        5,
        'huge.log',
        'Start of log\n${'x' * (2 * fileHeadBytes)}\nVisa number 12'.codeUnits,
      );
      final shot = await file(9, 'huge.png', png(40, 20));
      final stored = (await blobs.fileFor(
        shot.hash,
      ))!.openSync(mode: FileMode.append);
      stored.truncateSync(NoteMediaCaps.readBytes + 1);
      stored.closeSync();
      final media = await gather([
        note('a', 'Box', [log, shot]),
      ]);

      expect(media.notes.single.text, contains('Start of log'));
      expect(media.notes.single.text, isNot(contains('Visa number 12')));
      expect(media.images, isEmpty);
      expect(media.leftOut, ["Left out 1 file or picture Kapy AI can't read."]);
    });
  });

  testWidgets('a picture kept as a file goes as a picture', (tester) async {
    await tester.runAsync(() async {
      final shot = note('a', 'Shot', [await file(5, 'shot.png', png(40, 20))]);
      final media = await gather([shot]);

      expect(media.images.single.kind, KapyMediaKind.file);
    });
  });

  testWidgets('a drawing goes as a picture of it', (tester) async {
    await tester.runAsync(() async {
      final sketch = note(
        'a',
        Note.untitledDrawing,
        [],
        drawing: NoteDrawing([
          DrawElement(
            id: 'l',
            kind: DrawKind.line,
            points: [0, 0, 200, 100],
            z: 0,
          ),
        ]),
      );
      final media = await gather([sketch]);

      expect(media.images.single.kind, KapyMediaKind.drawing);
      expect(img.decodeJpg(media.images.single.jpeg), isNotNull);
      expect(media.read['a'], const KapyMediaRead(drawings: 1));
    });
  });

  testWidgets('words that do not fit the budget are cut and said so', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final long = note('a', 'Long', [
        await file(5, 'long.txt', List.filled(3000, 0x61)),
      ]);
      final media = await gather(
        [long],
        budget: const RetrievalBudget(
          notes: 12,
          chars: 1000,
          charsPerNote: 1000,
        ),
      );

      expect(media.notes.single.text.length, 1000);
      expect(media.leftOut, [
        "Left out part of what's in 1 note. There wasn't room for all of it.",
      ]);
    });
  });

  testWidgets('a picture not on this device yet is said left out', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final away = note('a', 'Away', [
        NoteImageRef(
          offset: 5,
          hash: 'f' * 64,
          key: key,
          mime: 'image/jpeg',
          width: 10,
          height: 10,
          bytes: 1,
        ),
      ]);
      final media = await gather([away]);

      expect(media.images, isEmpty);
      expect(media.leftOut, [
        "Left out 1 picture or file that isn't on this device yet.",
      ]);
    });
  });

  test('a note is found by what it holds', () async {
    final trip = note('a', 'Trip', [
      NoteImageRef(
        offset: 5,
        hash: 'h',
        key: key,
        mime: 'image/jpeg',
        width: 1,
        height: 1,
        bytes: 1,
      ),
    ]);
    expect(reader.wordsFor(trip), contains('photo'));
    expect(reader.wordsFor(note('b', 'Plain', [])), isEmpty);
  });
}
