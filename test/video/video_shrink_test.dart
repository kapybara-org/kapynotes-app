import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/attachment_limits.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/note_image_layout.dart';
import 'package:kapy_notes/ui/editor/video_shrink_card.dart';
import 'package:kapy_notes/video/video_ingest.dart';
import 'package:kapy_notes/video/video_shrink.dart';
import 'package:material_ui/material_ui.dart';

const mb = 1024 * 1024;
const minute = 60 * 1000;

/// A phone encoder that does what each test tells it to, when it is told.
class FakeShrinker implements VideoShrinker {
  final calls = <String>[];
  final cancelled = <String>[];
  final pending = <String, Completer<void>>{};
  final progress = <String, ValueChanged<double>>{};
  int? free = 10 * 1024 * mb;
  final plans = <ShrinkPlan>[];
  bool canShrinkResult = true;

  /// How big each copy comes out, in turn; 3 bytes once these run out.
  final sizes = <int>[];

  @override
  Future<Uint8List?> thumbnail(String path) async => null;

  @override
  Future<void> shrink({
    required String id,
    required String source,
    required String output,
    required ShrinkPlan plan,
    required ValueChanged<double> onProgress,
  }) {
    calls.add(id);
    plans.add(plan);
    progress[id] = onProgress;
    final done = Completer<void>();
    pending[id] = done;
    final size = sizes.isEmpty ? 3 : sizes.removeAt(0);
    return done.future.then((_) {
      File(output).openSync(mode: FileMode.write)
        ..setPositionSync(size - 1)
        ..writeByteSync(0)
        ..closeSync();
    });
  }

  @override
  Future<bool> canShrink(String path) async => canShrinkResult;

  @override
  Future<void> cancel(String id) async {
    cancelled.add(id);
    pending.remove(id)?.completeError(const ShrinkCancelled());
  }

  @override
  Future<int?> freeBytes() async => free;
}

/// Lets the queue finish what it does between two of the fake's steps. Its
/// temporary folder, the copy's size and the deletes are real disk work,
/// which comes back on the event loop only when the disk answers, so
/// [pumpEventQueue]'s fixed turns are not enough on a busy machine.
Future<void> settle() async {
  for (var i = 0; i < 50; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

NoteVideoRef readyVideo(String hash) => NoteVideoRef(
  offset: 0,
  hash: hash,
  key: Uint8List(32),
  mime: 'video/mp4',
  bytes: 80 * mb,
  width: 1280,
  height: 720,
  durationMs: 5 * minute,
);

LongVideo longVideo(
  String name, {
  required int durationMs,
  int bytes = 312 * mb,
}) => LongVideo(
  file: XFile('/nowhere/$name'),
  name: name,
  bytes: bytes,
  metadata: VideoMetadata(width: 1920, height: 1080, durationMs: durationMs),
  plan: planShrink(
    durationMs: durationMs,
    attachmentMaxBytes: proAttachmentMaxBytes,
  ),
);

void main() {
  group('the size of a smaller copy', () {
    test(
      'a 5-minute clip keeps the full bitrate and fits well under 100 MB',
      () {
        final plan = planShrink(
          durationMs: 5 * minute + 12000,
          attachmentMaxBytes: proAttachmentMaxBytes,
        )!;
        expect(plan.videoBitrate, shrinkVideoBitrate);
        expect(plan.estimatedBytes, 90792000);
        expect(describeShrinkEstimate(plan.estimatedBytes), 'about 85 MB');
      },
    );

    test('a longer clip gets a lower bitrate, never below the floor', () {
      final plan = planShrink(
        durationMs: 9 * minute,
        attachmentMaxBytes: proAttachmentMaxBytes,
      )!;
      expect(plan.videoBitrate, lessThan(shrinkVideoBitrate));
      expect(plan.videoBitrate, greaterThanOrEqualTo(shrinkMinVideoBitrate));
    });

    test('ten minutes is the longest that fits in 100 MB', () {
      final cutOff = maxShrinkDuration(proAttachmentMaxBytes);
      expect(cutOff.inMinutes, 10);
      expect(cutOff.inSeconds, 600);
      expect(
        planShrink(
          durationMs: cutOff.inMilliseconds,
          attachmentMaxBytes: proAttachmentMaxBytes,
        ),
        isNotNull,
      );
      expect(
        planShrink(
          durationMs: cutOff.inMilliseconds + 1000,
          attachmentMaxBytes: proAttachmentMaxBytes,
        ),
        isNull,
      );
    });

    test('every planned copy leaves room under the limit', () {
      final room = maxVideoSourceBytesFor(proAttachmentMaxBytes);
      for (var seconds = 1; seconds <= 600; seconds++) {
        final plan = planShrink(
          durationMs: seconds * 1000,
          attachmentMaxBytes: proAttachmentMaxBytes,
        )!;
        expect(
          plan.estimatedBytes,
          lessThanOrEqualTo(room * 0.95),
          reason: '$seconds s',
        );
      }
    });

    test('a copy over the limit is made again for less, once', () {
      final plan = planShrink(
        durationMs: 9 * minute,
        attachmentMaxBytes: proAttachmentMaxBytes,
      )!;
      final limit = maxVideoSourceBytesFor(proAttachmentMaxBytes);
      final again = replanShrink(
        plan,
        copyBytes: (limit * 1.4).round(),
        limitBytes: limit,
      )!;
      expect(again.videoBitrate, closeTo(plan.videoBitrate * 0.9 / 1.4, 2));
      expect(again.estimatedBytes, lessThan(plan.estimatedBytes));
      expect(
        replanShrink(plan, copyBytes: limit * 4, limitBytes: limit),
        isNull,
      );
    });

    test('no length, no plan', () {
      expect(
        planShrink(durationMs: 0, attachmentMaxBytes: proAttachmentMaxBytes),
        isNull,
      );
    });

    test('the copy keeps its shape, with its short side at 720', () {
      expect(
        shrunkSize(
          const VideoMetadata(width: 1920, height: 1080, durationMs: 1),
        ),
        (width: 1280, height: 720),
      );
      expect(
        shrunkSize(
          const VideoMetadata(width: 1080, height: 1920, durationMs: 1),
        ),
        (width: 720, height: 1280),
      );
      expect(
        shrunkSize(
          const VideoMetadata(width: 3840, height: 2160, durationMs: 1),
        ),
        (width: 1280, height: 720),
      );
      expect(
        shrunkSize(const VideoMetadata(width: 640, height: 480, durationMs: 1)),
        (width: 640, height: 480),
      );
    });
  });

  group('the words', () {
    test('lengths', () {
      expect(describeVideoLength(38 * minute + 20000), '38 minutes');
      expect(describeVideoLength(minute), '1 minute');
      expect(describeVideoLength(60 * minute), '1 hour');
      expect(describeVideoLength(72 * minute), '1 hour 12 minutes');
    });

    test('a video too long to fit even made smaller', () {
      expect(
        tooLongToShrinkMessage(
          longVideo('IMG_0043.MOV', durationMs: 38 * minute),
          attachmentMaxBytes: proAttachmentMaxBytes,
        ),
        'IMG_0043.MOV is 38 minutes, which is too long to fit in 100 MB, even '
        'made smaller. Try a shorter video.',
      );
      expect(
        tooLongToShrinkMessage(
          longVideo('image_picker_123.mov', durationMs: 38 * minute),
          attachmentMaxBytes: proAttachmentMaxBytes,
          others: 1,
        ),
        'This video is 38 minutes, which is too long to fit in 100 MB, even '
        'made smaller. Try a shorter video. 1 more could not be added.',
      );
    });
  });

  group('sorting a pick', () {
    late Directory folder;
    setUp(
      () async => folder = await Directory.systemTemp.createTemp('kapy-shrink'),
    );
    tearDown(() => folder.delete(recursive: true));

    Future<XFile> sized(String name, int bytes) async {
      final file = File('${folder.path}/$name');
      final raf = await file.open(mode: FileMode.write);
      await raf.setPosition(bytes - 1);
      await raf.writeByte(0);
      await raf.close();
      return XFile(file.path);
    }

    test(
      'long videos are planned, the rest pass, and an unreadable long one is refused as before',
      () async {
        final small = await sized('small.mp4', 10 * mb);
        final long = await sized('long.mov', 312 * mb);
        final hour = await sized('hour.mov', 900 * mb);
        final broken = await sized('broken.mov', 200 * mb);
        final sorted = await sortLongVideos(
          [small, long, hour, broken],
          attachmentMaxBytes: proAttachmentMaxBytes,
          metadataReader: (file) async => switch (file.path.split('/').last) {
            'long.mov' => const VideoMetadata(
              width: 1920,
              height: 1080,
              durationMs: 312000,
            ),
            'hour.mov' => const VideoMetadata(
              width: 1920,
              height: 1080,
              durationMs: 60 * minute,
            ),
            _ => null,
          },
        );
        expect(
          [for (final f in sorted.rest) f.name],
          ['small.mp4', 'broken.mov'],
        );
        expect([for (final v in sorted.long) v.name], ['long.mov', 'hour.mov']);
        expect(sorted.long.first.plan, isNotNull);
        expect(sorted.long.last.plan, isNull);
        expect(sorted.long.every((video) => video.phoneCanShrink), isTrue);
      },
    );

    test(
      'a long video this phone cannot convert is told apart up front',
      () async {
        final long = await sized('hdr.mov', 312 * mb);
        final sorted = await sortLongVideos(
          [long],
          attachmentMaxBytes: proAttachmentMaxBytes,
          metadataReader: (_) async => const VideoMetadata(
            width: 1920,
            height: 1080,
            durationMs: 312000,
          ),
          canShrink: (_) async => false,
        );
        final video = sorted.long.single;
        expect(video.plan, isNotNull);
        expect(video.phoneCanShrink, isFalse);
        expect(video.canOffer, isFalse);
        expect(
          cannotShrinkMessage(video, attachmentMaxBytes: proAttachmentMaxBytes),
          'hdr.mov is too big to add, and this phone can\'t make a smaller '
          'copy of it. Try a shorter clip, under 100 MB.',
        );
      },
    );
    for (final (platform, screen, device) in [
      (TargetPlatform.iOS, const Size(2048, 2732), 'iPad'),
      (TargetPlatform.android, const Size(2560, 1600), 'tablet'),
    ]) {
      testWidgets('on ${platform.name} with a tablet\'s screen, a video it '
          'cannot convert says this $device can\'t (KAP-981)', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.display.size = screen;
        tester.view.display.devicePixelRatio = 2;
        addTearDown(tester.view.display.reset);
        final long = await tester.runAsync(() => sized('hdr.mov', 312 * mb));
        final sorted = await tester.runAsync(
          () => sortLongVideos(
            [long!],
            attachmentMaxBytes: proAttachmentMaxBytes,
            metadataReader: (_) async => const VideoMetadata(
              width: 1920,
              height: 1080,
              durationMs: 312000,
            ),
            canShrink: (_) async => false,
          ),
        );
        expect(
          cannotShrinkMessage(
            sorted!.long.single,
            attachmentMaxBytes: proAttachmentMaxBytes,
          ),
          'hdr.mov is too big to add, and this $device can\'t make a smaller '
          'copy of it. Try a shorter clip, under 100 MB.',
        );
      });
    }
  });

  group('the phone channel', () {
    testWidgets('a video this phone cannot convert is read as unsupported', (
      tester,
    ) async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('kapynotes/video_shrink'),
            (call) async {
              calls.add(call.method);
              if (call.method == 'canShrink') return false;
              throw PlatformException(code: 'unsupported');
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('kapynotes/video_shrink'),
              null,
            ),
      );
      final shrinker = PlatformVideoShrinker();
      expect(await shrinker.canShrink('/a.mov'), isFalse);
      await expectLater(
        shrinker.shrink(
          id: 'a',
          source: '/a.mov',
          output: '/b.mp4',
          plan: planShrink(
            durationMs: 5 * minute,
            attachmentMaxBytes: proAttachmentMaxBytes,
          )!,
          onProgress: (_) {},
        ),
        throwsA(
          isA<ShrinkFailed>().having(
            (failed) => failed.reason,
            'reason',
            ShrinkFailure.unsupported,
          ),
        ),
      );
      expect(calls, ['canShrink', 'shrink']);
    });
  });

  group('the queue', () {
    late FakeShrinker shrinker;
    late List<(String, NoteVideoRef, NoteVideoRef)> published;
    late VideoShrinkQueue queue;
    late Directory folder;
    late BlobStore store;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('kapy-queue');
      store = BlobStore(directory: folder);
      shrinker = FakeShrinker();
      published = [];
      queue = VideoShrinkQueue(
        shrinker: shrinker,
        publish: (note, placeholder, ready) =>
            published.add((note, placeholder, ready)),
        ingest: (files, _, _) async {
          expect(files.single.name, endsWith('.mp4'));
          return VideoBatch(
            videos: [readyVideo('ready')],
            rejections: const [],
          );
        },
      );
    });
    tearDown(() => folder.delete(recursive: true));

    Future<List<ShrinkJob>> prepare(List<LongVideo> videos) => queue.prepare(
      videos,
      noteId: 'note',
      store: store,
      attachmentMaxBytes: proAttachmentMaxBytes,
    );

    test(
      'a place holds the copy\'s shape and never names a stored object',
      () async {
        final jobs = await prepare([
          longVideo('a.mov', durationMs: 5 * minute),
          longVideo('too-long.mov', durationMs: 38 * minute),
        ]);
        expect(jobs, hasLength(1));
        final place = jobs.single.placeholder;
        expect(isShrinkingHash(place.hash), isTrue);
        expect((place.width, place.height), (1280, 720));
        expect(place.durationMs, 5 * minute);
        expect(shrinker.calls, isEmpty);
      },
    );

    test(
      'copies are made one after the other, then put in their note',
      () async {
        final jobs = await prepare([
          longVideo('a.mov', durationMs: 5 * minute),
          longVideo('b.mov', durationMs: 3 * minute),
        ]);
        queue.start(jobs);
        await settle();
        expect(shrinker.calls, [jobs[0].hash]);
        expect(jobs[0].progress.value, 0);
        expect(jobs[1].progress.value, isNull);

        shrinker.progress[jobs[0].hash]!(0.42);
        expect(jobs[0].progress.value, 0.42);

        shrinker.pending[jobs[0].hash]!.complete();
        await settle();
        expect(published.single.$1, 'note');
        expect(published.single.$2.hash, jobs[0].hash);
        expect(published.single.$3.hash, 'ready');
        expect(queue.jobFor(jobs[0].hash), isNull);
        expect(shrinker.calls, [jobs[0].hash, jobs[1].hash]);
      },
    );

    test('Cancel stops the copy and puts nothing in the note', () async {
      final jobs = await prepare([
        longVideo('a.mov', durationMs: 5 * minute),
        longVideo('b.mov', durationMs: 3 * minute),
      ]);
      queue.start(jobs);
      await settle();
      queue.cancel(jobs[1].hash);
      queue.cancel(jobs[0].hash);
      await settle();
      expect(shrinker.cancelled, contains(jobs[0].hash));
      expect(published, isEmpty);
      expect(shrinker.calls, [jobs[0].hash]);
      expect(queue.jobFor(jobs[0].hash), isNull);
      expect(jobs[0].failure.value, isNull);
    });

    test(
      'no room on the phone fails before any work, and Try again starts over',
      () async {
        shrinker.free = 50 * mb;
        final jobs = await prepare([
          longVideo('a.mov', durationMs: 5 * minute),
        ]);
        queue.start(jobs);
        await settle();
        expect(jobs.single.failure.value, ShrinkFailure.noSpace);
        expect(shrinker.calls, isEmpty);

        shrinker.free = null;
        queue.retry(jobs.single.hash);
        await settle();
        expect(jobs.single.failure.value, isNull);
        expect(shrinker.calls, [jobs.single.hash]);
      },
    );

    test(
      'room for the copy alone is not enough: it is stored a second time',
      () async {
        final jobs = await prepare([
          longVideo('a.mov', durationMs: 5 * minute),
        ]);
        shrinker.free = (jobs.single.video.plan!.estimatedBytes * 1.5).round();
        queue.start(jobs);
        await settle();
        expect(jobs.single.failure.value, ShrinkFailure.noSpace);
        expect(shrinker.calls, isEmpty);
      },
    );

    test(
      'a copy the phone could not finish says so and can be tried again',
      () async {
        final jobs = await prepare([
          longVideo('a.mov', durationMs: 5 * minute),
        ]);
        queue.start(jobs);
        await settle();
        shrinker.pending[jobs.single.hash]!.completeError(
          const ShrinkFailed(ShrinkFailure.interrupted),
        );
        await settle();
        expect(jobs.single.failure.value, ShrinkFailure.interrupted);
        expect(queue.jobFor(jobs.single.hash), same(jobs.single));
        expect(published, isEmpty);

        queue.retry(jobs.single.hash);
        await settle();
        shrinker.pending[jobs.single.hash]!.complete();
        await settle();
        expect(published, hasLength(1));
      },
    );

    test(
      'a copy over the limit is made once more for less, then lands',
      () async {
        final limit = maxVideoSourceBytesFor(proAttachmentMaxBytes);
        shrinker.sizes.addAll([limit + mb, 3]);
        final jobs = await prepare([
          longVideo('a.mov', durationMs: 9 * minute),
        ]);
        queue.start(jobs);
        await settle();
        shrinker.progress[jobs.single.hash]!(1);
        shrinker.pending[jobs.single.hash]!.complete();
        await settle();
        expect(shrinker.calls, hasLength(2));
        expect(
          shrinker.plans.last.videoBitrate,
          lessThan(shrinker.plans.first.videoBitrate),
        );
        expect(jobs.single.progress.value, 0);
        expect(published, isEmpty);

        shrinker.pending[jobs.single.hash]!.complete();
        await settle();
        expect(published, hasLength(1));
        expect(jobs.single.failure.value, isNull);
      },
    );

    test('a copy still over the limit on its second try fails', () async {
      final limit = maxVideoSourceBytesFor(proAttachmentMaxBytes);
      shrinker.sizes.addAll([limit + mb, limit + mb]);
      final jobs = await prepare([longVideo('a.mov', durationMs: 9 * minute)]);
      queue.start(jobs);
      await settle();
      shrinker.pending[jobs.single.hash]!.complete();
      await settle();
      shrinker.pending[jobs.single.hash]!.complete();
      await settle();
      expect(shrinker.calls, hasLength(2));
      expect(jobs.single.failure.value, ShrinkFailure.tooBig);
      expect(published, isEmpty);
    });

    test('a phone that cannot convert the video fails it for good', () async {
      final jobs = await prepare([longVideo('a.mov', durationMs: 5 * minute)]);
      queue.start(jobs);
      await settle();
      shrinker.pending[jobs.single.hash]!.completeError(
        const ShrinkFailed(ShrinkFailure.unsupported),
      );
      await settle();
      expect(jobs.single.failure.value, ShrinkFailure.unsupported);
      expect(published, isEmpty);
    });

    test(
      'a copy that will not open as a video fails rather than landing',
      () async {
        queue = VideoShrinkQueue(
          shrinker: shrinker,
          publish: (note, placeholder, ready) =>
              published.add((note, placeholder, ready)),
          ingest: (_, _, _) async => const VideoBatch(
            videos: [],
            rejections: [
              (name: 'a.mp4', reason: VideoRejection.tooLarge, bytes: 101 * mb),
            ],
          ),
        );
        final jobs = await prepare([
          longVideo('a.mov', durationMs: 5 * minute),
        ]);
        queue.start(jobs);
        await settle();
        shrinker.pending[jobs.single.hash]!.complete();
        await settle();
        expect(jobs.single.failure.value, ShrinkFailure.interrupted);
        expect(published, isEmpty);
      },
    );
  });

  group('the card', () {
    Future<void> show(WidgetTester tester, ShrinkJob? job) => tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: VideoShrinkCard(
            job: job,
            box: imageBoxFor(
              countOnLine: 1,
              columnWidth: 358,
              aspectRatio: 16 / 9,
              maxHeight: 600,
            ),
            onCancel: () {},
            onRetry: () {},
            onRemove: () {},
          ),
        ),
      ),
    );

    testWidgets(
      'a video this phone cannot convert says so and offers no Try again',
      (tester) async {
        final jobs = await tester.runAsync(() async {
          final folder = await Directory.systemTemp.createTemp('kapy-card');
          addTearDown(() => folder.delete(recursive: true));
          return VideoShrinkQueue(
            shrinker: FakeShrinker(),
            publish: (_, _, _) {},
          ).prepare(
            [longVideo('a.mov', durationMs: 5 * minute)],
            noteId: 'note',
            store: BlobStore(directory: folder),
            attachmentMaxBytes: proAttachmentMaxBytes,
          );
        });
        jobs!.single.failure.value = ShrinkFailure.unsupported;
        await show(tester, jobs.single);
        expect(find.text('Could not make a smaller copy'), findsOneWidget);
        expect(
          find.text(
            'This phone can\'t make a smaller copy of this video. A shorter '
            'clip, under 100 MB, goes in as it is.',
          ),
          findsOneWidget,
        );
        expect(find.text('Try again'), findsNothing);
        expect(find.text('Remove'), findsOneWidget);
      },
    );

    testWidgets(
      'a copy that will not fit even made smaller offers no Try again',
      (tester) async {
        final jobs = await tester.runAsync(() async {
          final folder = await Directory.systemTemp.createTemp('kapy-card');
          addTearDown(() => folder.delete(recursive: true));
          return VideoShrinkQueue(
            shrinker: FakeShrinker(),
            publish: (_, _, _) {},
          ).prepare(
            [longVideo('a.mov', durationMs: 9 * minute)],
            noteId: 'note',
            store: BlobStore(directory: folder),
            attachmentMaxBytes: proAttachmentMaxBytes,
          );
        });
        jobs!.single.failure.value = ShrinkFailure.tooBig;
        await show(tester, jobs.single);
        expect(find.text('Could not make a smaller copy'), findsOneWidget);
        expect(
          find.text(
            'Even made smaller, it does not fit in 100 MB. Try a shorter '
            'video.',
          ),
          findsOneWidget,
        );
        expect(find.text('Try again'), findsNothing);
        expect(find.text('Remove'), findsOneWidget);
      },
    );
  });
}
