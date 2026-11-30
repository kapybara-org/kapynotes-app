import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/attachment_limits.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/video_shrink_card.dart';
import 'package:kapy_notes/video/video_ingest.dart';
import 'package:kapy_notes/video/video_shrink.dart';
import 'package:material_ui/material_ui.dart';

import 'keyboard_support.dart';
import 'sample_video.dart';
import 'sample_video_hard.dart';
import 'sample_video_hlg.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-video-shrink-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The phone's encoder held still, for pictures of each state.
class _HeldShrinker implements VideoShrinker {
  _HeldShrinker({this.free});

  final int? free;
  final progress = <ValueChanged<double>>[];
  final _copies = <Completer<void>>[];

  void fail(ShrinkFailure reason) =>
      _copies.last.completeError(ShrinkFailed(reason));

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
    progress.add(onProgress);
    final copy = Completer<void>();
    _copies.add(copy);
    return copy.future;
  }

  @override
  Future<bool> canShrink(String path) async => true;

  @override
  Future<void> cancel(String id) async {}

  @override
  Future<int?> freeBytes() async => free;
}

const _mb = 1024 * 1024;

/// KAP-473: a long video made smaller on the phone. First the real encoder,
/// on an 8-second 1080p clip at 60 frames a second: its copy must come out
/// 720p, as long as the clip, within its planned size, and Cancel must stop
/// it. A noisy clip is made too, with the retry the queue makes when a copy
/// comes out over its limit, and its sizes logged. The simulators encode in
/// software, which does not hold a bitrate on noise, so its size is not
/// judged here. Then each state the note shows, light and dark, for the
/// review.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<File> sample([String base64 = sampleVideoBase64]) async {
    final folder = await Directory.systemTemp.createTemp('shrink-sample');
    final file = File('${folder.path}/IMG_0042.MOV');
    await file.writeAsBytes(base64Decode(base64));
    return file;
  }

  /// A first frame's mean red, green and blue, and its mean saturation, each
  /// out of 255: enough to see a copy come out washed out or tinted.
  Future<({int r, int g, int b, int saturation})> colours(
    Uint8List jpeg,
  ) async {
    final codec = await ui.instantiateImageCodec(jpeg);
    final image = (await codec.getNextFrame()).image;
    final rgba = (await image.toByteData())!.buffer.asUint8List();
    var (r, g, b, s) = (0, 0, 0, 0);
    final pixels = rgba.length ~/ 4;
    for (var i = 0; i < rgba.length; i += 4) {
      final (pr, pg, pb) = (rgba[i], rgba[i + 1], rgba[i + 2]);
      r += pr;
      g += pg;
      b += pb;
      final high = [pr, pg, pb].reduce((x, y) => x > y ? x : y);
      final low = [pr, pg, pb].reduce((x, y) => x < y ? x : y);
      s += high == 0 ? 0 : (high - low) * 255 ~/ high;
    }
    return (
      r: r ~/ pixels,
      g: g ~/ pixels,
      b: b ~/ pixels,
      saturation: s ~/ pixels,
    );
  }

  for (final (kind, base64, judgeSize) in [
    ('an easy', sampleVideoBase64, true),
    ('a noisy', hardSampleVideoBase64, false),
    ('an HDR', hlgSampleVideoBase64, false),
  ]) {
    testWidgets(
      'the phone makes a 720p copy of $kind clip',
      (tester) async {
        final source = await sample(base64);
        final metadata = await readVideoMetadata(source);
        expect(metadata, isNotNull);
        final plan = planShrink(
          durationMs: metadata!.durationMs,
          attachmentMaxBytes: proAttachmentMaxBytes,
        )!;
        final output = '${source.parent.path}/copy.mp4';
        final shrinker = PlatformVideoShrinker();
        final thumbnail = await shrinker.thumbnail(source.path);
        expect(thumbnail, isNotNull);
        expect(thumbnail!.length, greaterThan(1000));

        final limit = (plan.estimatedBytes / shrinkTargetShare).floor();
        final copy = File(output);
        var seen = <double>[];
        var bytes = 0;
        ShrinkPlan? next = plan;
        for (var tries = 0; next != null && tries < 2; tries++) {
          seen = <double>[];
          final watch = Stopwatch()..start();
          await shrinker.shrink(
            id: 'sample',
            source: source.path,
            output: output,
            plan: next,
            onProgress: seen.add,
          );
          watch.stop();
          bytes = await copy.length();
          debugPrint(
            'KAP-473 shrink, $kind clip, try ${tries + 1}: '
            '${metadata.durationMs} ms of ${metadata.width}x'
            '${metadata.height} in ${watch.elapsedMilliseconds} ms, '
            '${source.lengthSync()} bytes to $bytes '
            '(planned ${next.estimatedBytes} at ${next.videoBitrate} b/s, '
            'limit $limit)',
          );
          if (bytes <= limit) break;
          next = tries == 0
              ? replanShrink(next, copyBytes: bytes, limitBytes: limit)
              : null;
          if (next != null) await copy.delete();
        }
        final before = await colours(thumbnail);
        final after = await colours((await shrinker.thumbnail(output))!);
        debugPrint('KAP-473 colours, $kind clip: source $before, copy $after');
        expect((after.r - before.r).abs(), lessThanOrEqualTo(20));
        expect((after.g - before.g).abs(), lessThanOrEqualTo(20));
        expect((after.b - before.b).abs(), lessThanOrEqualTo(20));
        expect(
          (after.saturation - before.saturation).abs(),
          lessThanOrEqualTo(25),
        );
        final shrunk = await readVideoMetadata(copy);
        expect(shrunk, isNotNull);
        expect((shrunk!.width, shrunk.height), (1280, 720));
        expect((shrunk.durationMs - metadata.durationMs).abs(), lessThan(300));
        if (judgeSize) expect(bytes, lessThanOrEqualTo(limit));
        expect(seen, isNotEmpty);
        expect(seen.last, 1);
        for (var i = 1; i < seen.length; i++) {
          expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
        }
      },
      // The emulator has no 10-bit HEVC decoder, so it cannot read an HDR
      // clip at all, so this is checked on the iPhone only.
      skip: base64 == hlgSampleVideoBase64 && Platform.isAndroid,
    );
  }

  testWidgets('Cancel stops the copy and leaves no file', (tester) async {
    final source = await sample();
    final metadata = (await readVideoMetadata(source))!;
    final output = '${source.parent.path}/cancelled.mp4';
    final shrinker = PlatformVideoShrinker();
    var asked = false;
    final copy = shrinker.shrink(
      id: 'cancelled',
      source: source.path,
      output: output,
      plan: planShrink(
        durationMs: metadata.durationMs,
        attachmentMaxBytes: proAttachmentMaxBytes,
      )!,
      onProgress: (_) {
        if (asked) return;
        asked = true;
        unawaited(shrinker.cancel('cancelled'));
      },
    );
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 50), () {
        if (!asked) {
          asked = true;
          unawaited(shrinker.cancel('cancelled'));
        }
      }),
    );
    await expectLater(copy, throwsA(isA<ShrinkCancelled>()));
    expect(File(output).existsSync(), isFalse);
  });

  for (final dark in [false, true]) {
    final look = dark ? 'dark' : 'light';

    Future<GlobalKey<NoteEditorState>> open(
      WidgetTester tester,
      VideoShrinkQueue queue,
      List<XFile> picked, {
      int plan = proAttachmentMaxBytes,
      List<({String name, VideoRejection reason, int bytes})> rejections =
          const [],
    }) async {
      final key = GlobalKey<NoteEditorState>();
      final engine = CalcEngine();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? KapyTheme.dark() : KapyTheme.light(),
          home: Scaffold(
            body: SafeArea(
              child: NoteEditor(
                key: key,
                noteId: 'shrink',
                initialBody:
                    'Kitchen renovation\nThe leak under the sink, '
                    'for Ravi:\n',
                images: BlobStore(
                  directory: await Directory.systemTemp.createTemp('shrink'),
                ),
                videoAcquirer: () async => picked,
                videoAttachmentMaxBytes: () => plan,
                videoIngestor: (_, _) async =>
                    VideoBatch(videos: const [], rejections: rejections),
                videoShrinks: queue,
                engine: engine,
                highlighter: Highlighter(engine.registry),
                resultsVisible: true,
                writingFont: WritingFont.handwritten,
                shortcuts: ShortcutPrefs(_MemoryStore())..load(),
                onDocumentChanged: (_, _, _, _) {},
                onSettingsPressed: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
      FocusManager.instance.primaryFocus?.unfocus();
      await settleKeyboard(tester, up: false);
      return key;
    }

    XFile clip(String name, int bytes) => XFile.fromData(
      Uint8List(0),
      name: name,
      path: '/picked/$name',
      length: bytes,
    );

    VideoShrinkQueue queueFor(VideoShrinker shrinker, int durationMs) =>
        VideoShrinkQueue(
          shrinker: shrinker,
          publish: (_, _, _) {},
          metadataReader: (_) async =>
              VideoMetadata(width: 1920, height: 1080, durationMs: durationMs),
        );

    testWidgets('the question, then the copy in the note, $look', (
      tester,
    ) async {
      final shrinker = _HeldShrinker();
      final key = await open(tester, queueFor(shrinker, 312000), [
        clip('IMG_0042.MOV', 312 * _mb),
      ]);
      unawaited(key.currentState!.pickAndInsertVideos());
      await tester.pumpAndSettle();
      expect(find.text('Add a smaller copy?'), findsOneWidget);
      await screenshot('video-shrink-question-$look', device: true);

      await tester.tap(find.text('Add smaller copy'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      shrinker.progress.single(0.42);
      await tester.pumpAndSettle();
      expect(find.byType(VideoShrinkCard), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final card = tester.getRect(find.byType(VideoShrinkCard));
      final cancel = tester.getRect(
        find.byKey(const ValueKey('video-shrink-cancel')),
      );
      expect(card.contains(cancel.topLeft), isTrue);
      expect(card.contains(cancel.bottomRight), isTrue);
      await screenshot('video-shrink-making-$look', device: true);

      await tester.tap(find.byKey(const ValueKey('video-shrink-cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(VideoShrinkCard), findsNothing);
      expect(find.text('Stopped. Nothing was added.'), findsOneWidget);
      expect(
        tester.state<NoteFieldState>(find.byType(NoteField)).handlesWanted,
        isFalse,
      );
      await screenshot('video-shrink-stopped-$look', device: true);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('two long videos, one question, $look', (tester) async {
      final key = await open(tester, queueFor(_HeldShrinker(), 312000), [
        clip('IMG_0042.MOV', 312 * _mb),
        clip('IMG_0049.MOV', 221 * _mb),
      ]);
      unawaited(key.currentState!.pickAndInsertVideos());
      await tester.pumpAndSettle();
      expect(find.text('Add smaller copies of 2 videos?'), findsOneWidget);
      await screenshot('video-shrink-two-$look', device: true);
    });

    testWidgets('too long even made smaller, $look', (tester) async {
      final key = await open(tester, queueFor(_HeldShrinker(), 38 * 60000), [
        clip('IMG_0043.MOV', 900 * _mb),
      ]);
      unawaited(key.currentState!.pickAndInsertVideos());
      final refusal = find.textContaining('which is too long to fit in 100 MB');
      for (var i = 0; i < 30 && refusal.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(refusal, findsOneWidget);
      expect(find.text('Add a smaller copy?'), findsNothing);
      await screenshot('video-shrink-too-long-$look', device: true);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a copy that could not be finished, $look', (tester) async {
      final shrinker = _HeldShrinker();
      final key = await open(tester, queueFor(shrinker, 312000), [
        clip('IMG_0042.MOV', 312 * _mb),
      ]);
      unawaited(key.currentState!.pickAndInsertVideos());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add smaller copy'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      shrinker.fail(ShrinkFailure.interrupted);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Keep Kapy Notes open while it works, then try again.'),
        findsOneWidget,
      );
      await screenshot('video-shrink-interrupted-$look', device: true);
    });

    testWidgets('a phone that cannot convert the video, $look', (tester) async {
      final shrinker = _HeldShrinker();
      final key = await open(tester, queueFor(shrinker, 312000), [
        clip('IMG_0042.MOV', 312 * _mb),
      ]);
      unawaited(key.currentState!.pickAndInsertVideos());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add smaller copy'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      shrinker.fail(ShrinkFailure.unsupported);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This phone can\'t make a smaller copy of this video. A shorter '
          'clip, under 100 MB, goes in as it is.',
        ),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsNothing);
      await screenshot('video-shrink-unsupported-$look', device: true);
    });

    testWidgets('no room on the phone, $look', (tester) async {
      final key = await open(
        tester,
        queueFor(_HeldShrinker(free: 10 * _mb), 312000),
        [clip('IMG_0042.MOV', 312 * _mb)],
      );
      unawaited(key.currentState!.pickAndInsertVideos());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add smaller copy'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Could not make a smaller copy'), findsOneWidget);
      await screenshot('video-shrink-no-room-$look', device: true);
    });

    testWidgets('Free, with the Pro line, $look', (tester) async {
      final key = await open(
        tester,
        queueFor(_HeldShrinker(), 312000),
        [clip('IMG_0042.MOV', 312 * _mb)],
        plan: freeAttachmentMaxBytes,
        rejections: [
          (
            name: 'IMG_0042.MOV',
            reason: VideoRejection.tooLarge,
            bytes: 312 * _mb,
          ),
        ],
      );
      unawaited(key.currentState!.pickAndInsertVideos());
      final proLine = find.textContaining(
        'With Pro, Kapy Notes can make this video smaller so it fits.',
      );
      for (var i = 0; i < 30 && proLine.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(proLine, findsOneWidget);
      await screenshot('video-shrink-free-$look', device: true);
      await tester.pump(const Duration(seconds: 7));
    });
  }
}
