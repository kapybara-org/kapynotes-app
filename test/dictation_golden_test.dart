import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/speech/local_model_store.dart';
import 'package:kapy_notes/speech/local_models.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/dictation_test.dart' show FakeMicrophone, FakeTranscriber;
import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// The composer's mic in each of its states, for KAPY-35: at rest, listening
/// with nothing heard live yet, writing the words out, one download away,
/// and with the microphone refused. The panel on a desktop, and the phone's
/// Kapy AI tab.
void main() {
  setUpAll(loadTestFonts);

  final shot = GlobalKey();
  final mic = find.byKey(const ValueKey('dictation-mic'));

  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('dictation-golden');
  });
  tearDown(() async {
    AppPlatform.debugTargetPlatformOverride = null;
    await temp.delete(recursive: true);
  });

  /// Decodes the pictures on screen, so a shot never catches one undrawn.
  Future<void> warm(WidgetTester tester) async {
    await tester.runAsync(() async {
      for (final element in find.byType(Image).evaluate()) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(mic);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
  }

  for (final brightness in Brightness.values) {
    final suffix = brightness.name;
    ThemeData theme() =>
        brightness == Brightness.dark ? KapyTheme.dark() : KapyTheme.light();

    Future<(DictationController, FakeMicrophone, FakeTranscriber)> panel(
      WidgetTester tester, {
      LocalModelStore? models,
    }) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view
        ..physicalSize = const Size(400, 360)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final microphone = FakeMicrophone();
      final device = FakeTranscriber('device');
      final dictation = DictationController(
        recorder: () => microphone,
        device: device,
        tempDirectory: temp,
        models: models,
      );
      addTearDown(dictation.dispose);
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      controller.composer.text = 'What’s on my list for';
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: MaterialApp(
            theme: theme(),
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              body: Builder(
                builder: (context) => ColoredBox(
                  color: context.palette.sidebarBackground,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      width: 360,
                      height: 340,
                      child: KapyAiPanel(
                        kapyAi: FakeKapyAi(pro: true),
                        controller: controller,
                        noteOf: (id) => (title: 'Note $id', archived: false),
                        onOpenNote: (_) {},
                        onManageAccounts: () {},
                        onClose: () {},
                        dictation: dictation,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await warm(tester);
      return (dictation, microphone, device);
    }

    Future<void> expectShot(String name) async {
      await expectLater(
        find.byKey(shot),
        matchesGoldenFile('goldens/dictation_$name.png'),
      );
      debugDefaultTargetPlatformOverride = null;
    }

    testWidgets('the mic at rest, $suffix', (tester) async {
      await panel(tester);
      await expectShot('rest_$suffix');
    });

    testWidgets('listening, before any words, $suffix', (tester) async {
      final (_, microphone, _) = await panel(tester);
      await tap(tester);
      microphone.levels.add(-24);
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      await expectShot('listening_$suffix');
    });

    testWidgets('writing the words out, $suffix', (tester) async {
      final (dictation, _, device) = await panel(tester);
      await tap(tester);
      final writing = Completer<void>();
      device.hold = writing.future;
      await tester.runAsync(() async {
        await tester.tap(mic);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 400));
      expect(dictation.phase, DictationPhase.working);
      await expectShot('working_$suffix');
      writing.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    });

    testWidgets('one download away, $suffix', (tester) async {
      final models = LocalModelStore(catalogue: localSpeechModels);
      addTearDown(models.dispose);
      final (_, _, device) = await panel(tester, models: models);
      device.state = TranscriberReadiness.needsDownload;
      await tap(tester);
      await expectShot('download_$suffix');
    });

    testWidgets('the microphone refused, $suffix', (tester) async {
      final (_, microphone, _) = await panel(tester);
      microphone.permission = false;
      await tap(tester);
      await expectShot('denied_$suffix');
    });

    testWidgets("the phone's ask box, listening, $suffix", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      tester.view
        ..physicalSize = const Size(390, 520)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dictation = DictationController(
        recorder: FakeMicrophone.new,
        device: FakeTranscriber('device'),
        tempDirectory: temp,
      );
      addTearDown(dictation.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: MaterialApp(
            theme: theme(),
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              body: KapyAskBox(
                kapyAi: FakeKapyAi(pro: true),
                matches: (_, _, _, _) => const SizedBox.shrink(),
                onDone: (_) {},
                dictation: dictation,
              ),
            ),
          ),
        ),
      );
      await warm(tester);
      await tap(tester);
      await expectShot('phone_listening_$suffix');
    });
  }
}
