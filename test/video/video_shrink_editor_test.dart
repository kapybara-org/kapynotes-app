import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/attachment_limits.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/video_shrink_card.dart';
import 'package:kapy_notes/video/video_ingest.dart';
import 'package:kapy_notes/video/video_shrink.dart';
import 'package:material_ui/material_ui.dart';

import '../support/desk.dart';
import '../test_fonts.dart';
import 'video_shrink_test.dart' show FakeShrinker, mb, minute;

/// A picked clip of [bytes] and [durationMs], read without touching a disk.
XFile clip(String name, int bytes) => XFile.fromData(
  Uint8List(0),
  name: name,
  path: '/picked/$name',
  length: bytes,
);

void main() {
  late Directory folder;
  late BlobStore store;
  setUpAll(() async {
    await loadTestFonts();
    folder = await Directory.systemTemp.createTemp('kapy-shrink-editor');
    store = BlobStore(directory: folder);
  });
  tearDownAll(() => folder.delete(recursive: true));

  final lengths = <String, int>{
    'IMG_0042.MOV': 5 * minute + 12000,
    'IMG_0049.MOV': 3 * minute + 40000,
    'IMG_0043.MOV': 38 * minute,
  };

  late FakeShrinker shrinker;
  late VideoShrinkQueue queue;
  late List<String> ingested;

  setUp(() {
    shrinker = FakeShrinker();
    ingested = [];
    queue = VideoShrinkQueue(
      shrinker: shrinker,
      publish: (_, _, _) {},
      metadataReader: (_) async => null,
    );
  });

  Future<Desk> open(
    WidgetTester tester,
    List<XFile> picked, {
    int plan = proAttachmentMaxBytes,
    List<({String name, VideoRejection reason, int bytes})> rejections =
        const [],
    VoidCallback? onSeePro,
  }) async {
    queue = VideoShrinkQueue(
      shrinker: shrinker,
      publish: (_, _, _) {},
      metadataReader: (file) async => VideoMetadata(
        width: 1920,
        height: 1080,
        durationMs: lengths[file.path.split('/').last]!,
      ),
    );
    final desk = Desk(tester);
    await desk.open(
      'The leak under the sink, for Ravi:',
      images: store,
      window: const Size(390, 844),
      videoAcquirer: () async => picked,
      videoAttachmentMaxBytes: () => plan,
      videoIngestor: (files, _) async {
        ingested.addAll([for (final file in files) file.name]);
        return VideoBatch(videos: const [], rejections: rejections);
      },
      videoShrinks: queue,
      onSeePro: onSeePro,
    );
    return desk;
  }

  Future<void> pick(WidgetTester tester, Desk desk) async {
    unawaited(desk.editor.pickAndInsertVideos());
    await tester.pumpAndSettle();
  }

  /// Lets the queue's real file work (its scratch folder) run.
  Future<void> work(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  testWidgets(
    'Pro: a long video is asked about, then made in the note with its progress',
    (tester) async {
      final desk = await open(tester, [clip('IMG_0042.MOV', 312 * mb)]);
      await pick(tester, desk);

      expect(find.text('Add a smaller copy?'), findsOneWidget);
      expect(find.text('IMG_0042.MOV'), findsOneWidget);
      expect(find.textContaining('5:12 · 312 MB'), findsOneWidget);
      expect(find.textContaining('about 85 MB'), findsOneWidget);
      expect(
        find.text(
          'Videos can be up to 100 MB. Kapy Notes can add a smaller copy '
          'instead. It looks a little less sharp and takes a few minutes. Your '
          'original stays on your phone.',
        ),
        findsOneWidget,
      );
      expect(ingested, isEmpty);

      await tester.tap(find.text('Add smaller copy'));
      await tester.pumpAndSettle();
      await work(tester);

      expect(find.byType(VideoShrinkCard), findsOneWidget);
      expect(desk.attachments.single.hash, startsWith('shrinking-'));
      expect(find.text('Making a smaller copy'), findsOneWidget);
      expect(
        find.text('Keep Kapy Notes open until it is done.'),
        findsOneWidget,
      );
      expect(find.text('0%'), findsOneWidget);

      shrinker.progress.values.single(0.42);
      await tester.pump();
      expect(find.text('42%'), findsOneWidget);

      final card = tester.getRect(find.byType(VideoShrinkCard));
      final cancel = tester.getRect(
        find.byKey(const ValueKey('video-shrink-cancel')),
      );
      expect(card.contains(cancel.topLeft), isTrue);
      expect(card.contains(cancel.bottomRight), isTrue);
    },
  );

  testWidgets('Cancel in the question adds nothing and makes nothing', (
    tester,
  ) async {
    final desk = await open(tester, [clip('IMG_0042.MOV', 312 * mb)]);
    await pick(tester, desk);
    await tester.tap(find.byKey(const ValueKey('video-shrink-no')));
    await tester.pumpAndSettle();
    await work(tester);

    expect(desk.attachments, isEmpty);
    expect(shrinker.calls, isEmpty);
  });

  testWidgets('Cancel on the card stops the copy and says nothing was added', (
    tester,
  ) async {
    final desk = await open(tester, [clip('IMG_0042.MOV', 312 * mb)]);
    await pick(tester, desk);
    await tester.tap(find.text('Add smaller copy'));
    await tester.pumpAndSettle();
    await work(tester);

    await tester.tap(find.byKey(const ValueKey('video-shrink-cancel')));
    await tester.pump();
    await work(tester);

    expect(shrinker.cancelled, hasLength(1));
    expect(desk.attachments, isEmpty);
    expect(find.byType(VideoShrinkCard), findsNothing);
    expect(find.text('Stopped. Nothing was added.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets(
    'a copy that could not be finished says why, and Try again starts over',
    (tester) async {
      final desk = await open(tester, [clip('IMG_0042.MOV', 312 * mb)]);
      await pick(tester, desk);
      await tester.tap(find.text('Add smaller copy'));
      await tester.pumpAndSettle();
      await work(tester);

      shrinker.pending.values.single.completeError(
        const ShrinkFailed(ShrinkFailure.interrupted),
      );
      await work(tester);
      expect(find.text('Could not make a smaller copy'), findsOneWidget);
      expect(
        find.text('Keep Kapy Notes open while it works, then try again.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('video-shrink-retry')));
      await tester.pump();
      await work(tester);
      expect(shrinker.calls, hasLength(2));
      expect(find.text('Making a smaller copy'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('video-shrink-cancel')));
      await tester.pump();
      await work(tester);
      expect(desk.attachments, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    },
  );

  testWidgets(
    'no room on the phone says what will help, and Remove takes the place away',
    (tester) async {
      shrinker.free = 10 * mb;
      final desk = await open(tester, [clip('IMG_0042.MOV', 312 * mb)]);
      await pick(tester, desk);
      await tester.tap(find.text('Add smaller copy'));
      await tester.pumpAndSettle();
      await work(tester);

      expect(
        find.text(
          'There is not enough space on your phone. Free some space, then try again.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('video-shrink-remove')));
      await tester.pump();
      expect(desk.attachments, isEmpty);
      expect(queue.jobFor('anything'), isNull);
    },
  );

  testWidgets(
    'Pro: a video too long even made smaller is refused at once, from its length',
    (tester) async {
      final desk = await open(tester, [clip('IMG_0043.MOV', 900 * mb)]);
      await pick(tester, desk);

      expect(find.text('Add a smaller copy?'), findsNothing);
      expect(
        find.text(
          'IMG_0043.MOV is 38 minutes, which is too long to fit in 100 MB, even '
          'made smaller. Try a shorter video.',
        ),
        findsOneWidget,
      );
      expect(shrinker.calls, isEmpty);
      expect(desk.attachments, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    },
  );

  testWidgets(
    'Pro: a video this phone cannot convert is refused at once, with the limit',
    (tester) async {
      shrinker.canShrinkResult = false;
      final desk = await open(tester, [clip('IMG_0042.MOV', 312 * mb)]);
      await pick(tester, desk);

      expect(find.text('Add a smaller copy?'), findsNothing);
      expect(
        find.text(
          'IMG_0042.MOV is too big to add, and this phone can\'t make a '
          'smaller copy of it. Try a shorter clip, under 100 MB.',
        ),
        findsOneWidget,
      );
      expect(shrinker.calls, isEmpty);
      expect(desk.attachments, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    },
  );

  testWidgets(
    'Pro: two long videos share one question, and the second waits its turn',
    (tester) async {
      final desk = await open(tester, [
        clip('small.mp4', 20 * mb),
        clip('IMG_0042.MOV', 312 * mb),
        clip('IMG_0049.MOV', 221 * mb),
      ]);
      await pick(tester, desk);

      expect(ingested, ['small.mp4']);
      expect(find.text('Add smaller copies of 2 videos?'), findsOneWidget);
      await tester.tap(find.text('Add smaller copies'));
      await tester.pumpAndSettle();
      await work(tester);

      expect(find.byType(VideoShrinkCard), findsNWidgets(2));
      expect(find.text('Making a smaller copy'), findsOneWidget);
      expect(find.text('Waiting to make a smaller copy'), findsOneWidget);
      expect(shrinker.calls, hasLength(1));
    },
  );

  group('Free', () {
    const tooBig =
        'IMG_0042.MOV (312 MB) is too big to add. Videos can be up '
        'to 25 MB. Try a shorter clip.';

    testWidgets('a video Pro would add as a smaller copy says so', (
      tester,
    ) async {
      final desk = await open(
        tester,
        [clip('IMG_0042.MOV', 312 * mb)],
        plan: freeAttachmentMaxBytes,
        rejections: [
          (
            name: 'IMG_0042.MOV',
            reason: VideoRejection.tooLarge,
            bytes: 312 * mb,
          ),
        ],
      );
      await pick(tester, desk);

      expect(find.text('Add a smaller copy?'), findsNothing);
      expect(
        find.text(
          '$tooBig With Pro, Kapy Notes can make this video smaller so it fits.',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('its See Pro opens the page that sells Pro', (tester) async {
      var opened = 0;
      final desk = await open(
        tester,
        [clip('IMG_0042.MOV', 312 * mb)],
        plan: freeAttachmentMaxBytes,
        rejections: [
          (
            name: 'IMG_0042.MOV',
            reason: VideoRejection.tooLarge,
            bytes: 312 * mb,
          ),
        ],
        onSeePro: () => opened++,
      );
      await pick(tester, desk);
      await tester.tap(find.text('See Pro'));
      await tester.pump();
      expect(opened, 1);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a video this phone cannot convert gets no Pro line', (
      tester,
    ) async {
      shrinker.canShrinkResult = false;
      final desk = await open(
        tester,
        [clip('IMG_0042.MOV', 312 * mb)],
        plan: freeAttachmentMaxBytes,
        rejections: [
          (
            name: 'IMG_0042.MOV',
            reason: VideoRejection.tooLarge,
            bytes: 312 * mb,
          ),
        ],
        onSeePro: () {},
      );
      await pick(tester, desk);

      expect(find.text(tooBig), findsOneWidget);
      expect(find.text('See Pro'), findsNothing, reason: 'Pro would not help');
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a video too long even for Pro gets the refusal alone', (
      tester,
    ) async {
      final desk = await open(
        tester,
        [clip('IMG_0043.MOV', 900 * mb)],
        plan: freeAttachmentMaxBytes,
        rejections: [
          (
            name: 'IMG_0043.MOV',
            reason: VideoRejection.tooLarge,
            bytes: 900 * mb,
          ),
        ],
      );
      await pick(tester, desk);

      expect(
        find.text(
          'IMG_0043.MOV (900 MB) is too big to add. Videos can be up to 25 MB. '
          'Try a shorter clip.',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a video Pro would add as it is gets the refusal alone', (
      tester,
    ) async {
      final desk = await open(
        tester,
        [clip('IMG_0042.MOV', 60 * mb)],
        plan: freeAttachmentMaxBytes,
        rejections: [
          (
            name: 'IMG_0042.MOV',
            reason: VideoRejection.tooLarge,
            bytes: 60 * mb,
          ),
        ],
      );
      await pick(tester, desk);

      expect(
        find.text(
          'IMG_0042.MOV (60 MB) is too big to add. Videos can be up to 25 MB. '
          'Try a shorter clip.',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 7));
    });
  });

  testWidgets(
    'a place whose copy this device is not making can only be removed',
    (tester) async {
      final orphan = NoteVideoRef(
        offset: 34,
        hash: 'shrinking-left',
        key: Uint8List(32),
        mime: 'video/mp4',
        bytes: 80 * mb,
        width: 1280,
        height: 720,
        durationMs: 5 * minute,
      );
      final desk = Desk(tester);
      await desk.open(
        'The leak under the sink, for Ravi:${NoteAttachmentRef.placeholder}',
        images: store,
        window: const Size(390, 844),
        initialAttachments: [orphan],
        videoShrinks: queue,
      );
      expect(find.text('Waiting for a smaller copy'), findsOneWidget);
      expect(
        find.textContaining(
          'The phone this video was added from makes the copy',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('video-shrink-retry')), findsNothing);
      expect(find.byKey(const ValueKey('video-shrink-cancel')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('video-shrink-remove')));
      await tester.pump();
      expect(desk.attachments, isEmpty);
    },
  );
}
