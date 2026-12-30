import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/editor/voice_recording_bar.dart';

import 'test_fonts.dart';

VoiceRecordingSession session({
  double level = 0,
  int sampleSequence = 0,
  Duration elapsed = const Duration(seconds: 12),
  bool paused = false,
  bool interrupted = false,
  bool finishing = false,
  bool starting = false,
  bool silent = false,
  Duration? heldAt,
}) => VoiceRecordingSession(
  noteId: 'note-1',
  level: level,
  sampleSequence: sampleSequence,
  elapsed: elapsed,
  paused: paused,
  interrupted: interrupted,
  finishing: finishing,
  starting: starting,
  silent: silent,
  heldAt: heldAt,
);

Widget harness(
  VoiceRecordingSession value, {
  Brightness brightness = Brightness.dark,
  VoidCallback? onCancel,
  VoidCallback? onKeep,
  VoidCallback? onChooseMicrophone,
  VoidCallback? onStop,
}) => MaterialApp(
  theme: brightness == Brightness.dark ? KapyTheme.dark() : KapyTheme.light(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: VoiceRecordingBar(
        session: value,
        onPause: () {},
        onResume: () {},
        onCancel: onCancel ?? () {},
        onStop: onStop ?? () {},
        onKeep: onKeep ?? () {},
        onChooseMicrophone: onChooseMicrophone ?? () {},
      ),
    ),
  ),
);

RecordingWaveformPainter waveform(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.byKey(const ValueKey('recording-waveform')),
            )
            .painter!
        as RecordingWaveformPainter;

Future<void> buildHistory(WidgetTester tester) async {
  const levels = [0.12, 0.28, 0.72, 0.44, 0.9, 0.36, 0.64, 0.18];
  await tester.pumpWidget(harness(session()));
  for (var index = 0; index < levels.length; index++) {
    await tester.pumpWidget(
      harness(session(level: levels[index], sampleSequence: index + 1)),
    );
  }
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
  });

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
  });

  testWidgets('turns microphone levels into a bounded live waveform', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await buildHistory(tester);

    final painter = waveform(tester);
    expect(painter.levels, hasLength(40));
    expect(painter.levels.where((level) => level > 0), hasLength(8));
    expect(painter.levels.last, 0.18);
    expect(painter.active, isTrue);
    expect(find.text('Recording'), findsOneWidget);
    expect(find.byTooltip('Pause recording'), findsOneWidget);
    expect(find.byTooltip('Discard recording'), findsOneWidget);
    expect(find.byTooltip('Stop and keep recording'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('recording-stop'))),
      const Size.square(32),
    );
  });

  testWidgets('keeps the waveform but clearly marks a pause', (tester) async {
    tester.view.physicalSize = const Size(600, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await buildHistory(tester);
    await tester.pumpWidget(
      harness(session(level: 0, sampleSequence: 8, paused: true)),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Recording paused'), findsOneWidget);
    expect(find.byTooltip('Resume recording'), findsOneWidget);
    expect(waveform(tester).active, isFalse);
    expect(waveform(tester).levels.where((level) => level > 0), hasLength(8));
  });

  testWidgets('uses the waveform well for compact interruption feedback', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.physicalSize = const Size(320, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(harness(session(interrupted: true)));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Recording interrupted'), findsOneWidget);
    expect(find.byTooltip('Resume recording'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('recording-stop'))),
      const Size.square(48),
    );
    expect(tester.takeException(), isNull);
  });

  group('a silent microphone (KAP-424)', () {
    for (final width in [600.0, 320.0]) {
      testWidgets('stops the clock and asks, whole, at ${width.toInt()} px', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final chosen = <String>[];

        await tester.pumpWidget(
          harness(
            session(
              elapsed: const Duration(seconds: 40),
              silent: true,
              heldAt: const Duration(seconds: 5),
            ),
            onCancel: () => chosen.add('discard'),
            onKeep: () => chosen.add('keep'),
            onChooseMicrophone: () => chosen.add('microphone'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final status = find.text('No sound coming in');
        expect(status, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
          isFalse,
          reason: 'cut short to an ellipsis',
        );
        // The clock stays where the silence was found, not where the
        // recording underneath has got to.
        expect(find.text('0:05'), findsOneWidget);
        expect(find.text('0:40'), findsNothing);
        expect(find.byKey(const ValueKey('recording-waveform')), findsNothing);
        expect(tester.takeException(), isNull);
        expect(
          tester
              .getSemantics(find.byType(VoiceRecordingBar))
              .getSemanticsData()
              .flagsCollection
              .isLiveRegion,
          isTrue,
        );
        expect(
          tester
              .getSemantics(find.byType(VoiceRecordingBar))
              .getSemanticsData()
              .label,
          'No sound coming in, 0:05',
        );

        await tester.tap(find.text('Keep recording'));
        await tester.tap(find.text('Choose microphone'));
        await tester.tap(find.text('Discard'));
        expect(chosen, ['keep', 'microphone', 'discard']);
      });

      testWidgets('kept on, is still told in words, whole, at '
          '${width.toInt()} px', (tester) async {
        tester.view.physicalSize = Size(width, 100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          harness(session(elapsed: const Duration(seconds: 4), silent: true)),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final status = find.text('No sound coming in');
        expect(status, findsOneWidget);
        expect(find.text('Recording'), findsNothing);
        expect(
          tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
          isFalse,
          reason: 'cut short to an ellipsis',
        );
        expect(find.text('0:04'), findsOneWidget);
        expect(find.byKey(const ValueKey('recording-stop')), findsOneWidget);
        // Told once, as the clock stopped: kept on, it would be spoken again
        // with every second.
        expect(
          tester
              .getSemantics(find.byType(VoiceRecordingBar))
              .getSemanticsData()
              .flagsCollection
              .isLiveRegion,
          isFalse,
        );
      });
    }

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets('says why whole in a narrow pane on ${platform.name}', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        for (final width in [464.0, 480.0, 500.0, 520.0, 540.0, 564.0]) {
          tester.view.physicalSize = Size(width, 200);
          await tester.pumpWidget(
            harness(session(silent: true, heldAt: const Duration(seconds: 5))),
          );
          await tester.pump(const Duration(milliseconds: 200));
          expect(tester.takeException(), isNull, reason: '$width px');
          expect(
            tester
                .renderObject<RenderParagraph>(find.text('No sound coming in'))
                .didExceedMaxLines,
            isFalse,
            reason: 'cut short at $width px',
          );
        }
      });
    }

    for (final width in [390.0, 320.0]) {
      testWidgets('on a ${width.toInt()} px phone, the time keeps the live '
          "bar's room before Stop", (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        tester.view.physicalSize = Size(width, 200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          harness(session(silent: true, heldAt: const Duration(seconds: 5))),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final time = tester.getRect(
          find.byKey(const ValueKey('recording-elapsed')),
        );
        final stop = tester.getRect(
          find.byKey(const ValueKey('recording-stop')),
        );
        expect(stop.left - time.right, closeTo(8, 0.01));
      });
    }

    for (final width in [600.0, 320.0]) {
      testWidgets('one press where Stop was stops it, held or not, at '
          '${width.toInt()} px', (tester) async {
        tester.view.physicalSize = Size(width, 200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final chosen = <String>[];
        Widget bar(Duration? heldAt) => harness(
          session(
            elapsed: const Duration(seconds: 5),
            silent: true,
            heldAt: heldAt,
          ),
          onStop: () => chosen.add('stop'),
          onKeep: () => chosen.add('keep'),
        );

        await tester.pumpWidget(bar(null));
        final stop = tester.getCenter(
          find.byKey(const ValueKey('recording-stop')),
        );
        await tester.pumpWidget(bar(const Duration(seconds: 5)));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        await tester.tapAt(stop);
        expect(chosen, ['stop']);
      });
    }

    testWidgets('says the same while held, however long the silence', (
      tester,
    ) async {
      String label() => tester
          .getSemantics(find.byType(VoiceRecordingBar))
          .getSemanticsData()
          .label;
      for (final seconds in [5, 6, 30]) {
        await tester.pumpWidget(
          harness(
            session(
              elapsed: Duration(seconds: seconds),
              silent: true,
              heldAt: const Duration(seconds: 5),
            ),
          ),
        );
        expect(label(), 'No sound coming in, 0:05');
      }
    });

    testWidgets('on a phone, the choices share one line and open Settings', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.physicalSize = const Size(390, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        harness(
          session(
            elapsed: const Duration(seconds: 9),
            silent: true,
            heldAt: const Duration(seconds: 5),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(find.text('Choose microphone'), findsNothing);
      final discard = tester.getCenter(find.text('Discard'));
      final settings = tester.getCenter(find.text('Open Settings'));
      final keep = tester.getCenter(find.text('Keep recording'));
      expect(settings.dy, closeTo(discard.dy, 0.01));
      expect(keep.dy, closeTo(discard.dy, 0.01));
      expect(discard.dx, lessThan(settings.dx));
      expect(settings.dx, lessThan(keep.dx));
    });
  });

  testWidgets('says nothing of recording until the microphone has started', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      harness(session(elapsed: Duration.zero, starting: true)),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Starting…'), findsOneWidget);
    expect(find.text('Recording'), findsNothing);
    expect(waveform(tester).active, isFalse);
  });

  testWidgets('replaces actions with calm progress while saving', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(harness(session(finishing: true)));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Saving voice note…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const ValueKey('recording-stop')), findsNothing);
    expect(find.byTooltip('Discard recording'), findsNothing);
  });

  testWidgets('keeps its controls clear of the home indicator', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(harness(session()));
    await tester.pumpAndSettle();

    final bar = tester.getRect(find.byType(VoiceRecordingBar));
    // It stands in for the footer, so it holds the same edge: background to
    // the bottom of the screen, buttons above the indicator.
    expect(bar.bottom, closeTo(844, 0.01));
    expect(bar.height, closeTo(AppControlMetrics.footerHeight + 34, 0.01));
    expect(
      tester.getRect(find.byKey(const ValueKey('recording-stop'))).bottom,
      lessThanOrEqualTo(844 - 34),
    );
  });

  testWidgets('desktop active recording bar golden', (tester) async {
    tester.view.physicalSize = const Size(600, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await buildHistory(tester);

    await expectLater(
      find.byType(VoiceRecordingBar),
      matchesGoldenFile('goldens/voice_recording_bar_desktop_dark.png'),
    );
  });
}
