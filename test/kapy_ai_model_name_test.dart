import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_mentions.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/dictation_test.dart' show FakeMicrophone, FakeTranscriber;
import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

final _day = DateTime(2027, 1, 8);

/// The model's name on the composer of the side panel, as wide as it is on
/// a 7-inch Android tablet on its side (300 dp), and wider.
void main() {
  setUpAll(loadTestFonts);

  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('model'));
  tearDown(() async {
    AppPlatform.debugTargetPlatformOverride = null;
    await temp.delete(recursive: true);
  });

  final name = find.descendant(
    of: find.byKey(const ValueKey('kapy-ai-model-button')),
    matching: find.byType(Text),
  );

  Future<void> pump(
    WidgetTester tester, {
    required double width,
    KapyModel model = KapyModel.cloud,
    CloudUsage? usage,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    tester.view
      ..physicalSize = const Size(960, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dictation = DictationController(
      recorder: () => FakeMicrophone(),
      device: FakeTranscriber('device'),
      tempDirectory: temp,
    );
    addTearDown(dictation.dispose);
    final ai = FakeKapyAi(pro: true, usage: usage)..set(model: model);
    final controller = KapyAiPanelController()..open();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: SizedBox(
              width: width,
              height: 600,
              child: KapyAiPanel(
                kapyAi: ai,
                controller: controller,
                noteOf: (id) => (title: 'Note $id', archived: false),
                onOpenNote: (_) {},
                onManageAccounts: () {},
                onClose: () {},
                dictation: dictation,
                mentionPlace: () => KapyMentionPlace(
                  notes: [
                    Note(
                      id: 'a',
                      body: 'Trip',
                      createdAt: _day,
                      updatedAt: _day,
                    ),
                  ],
                  today: _day,
                  notesOnDay: (_) => const [],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  String shown(WidgetTester tester) => tester.widget<Text>(name).data!;
  bool cut(WidgetTester tester) =>
      tester.renderObject<RenderParagraph>(name).didExceedMaxLines;

  testWidgets('on the 7-inch panel the name is whole, in its short form', (
    tester,
  ) async {
    await pump(tester, width: 300);
    expect(shown(tester), 'Cloud');
    expect(cut(tester), isFalse);
  });

  testWidgets('on the 7-inch panel the device model is whole too', (
    tester,
  ) async {
    await pump(
      tester,
      width: 300,
      model: const KapyModel(
        kind: KapyModelKind.device,
        id: 'gemma',
        label: 'Gemma',
      ),
    );
    expect(shown(tester), 'This device');
    expect(cut(tester), isFalse);
  });

  testWidgets('with no Cloud left, the panel says only what is left', (
    tester,
  ) async {
    final usage = CloudUsage(
      remaining: 0,
      limit: 500,
      resetsAt: DateTime(2027, 2),
    );
    await pump(tester, width: 300, usage: usage);
    expect(shown(tester), '0 left');
    expect(cut(tester), isFalse);
    await pump(tester, width: 400, usage: usage);
    expect(shown(tester), 'Kapy AI Cloud · 0 left');
    expect(cut(tester), isFalse);
  });

  testWidgets('where the whole name fits, it is unchanged', (tester) async {
    await pump(tester, width: 320);
    expect(shown(tester), 'Kapy AI Cloud');
    expect(cut(tester), isFalse);
    await pump(tester, width: 380);
    expect(shown(tester), 'Kapy AI Cloud');
  });

  testWidgets('a name that fits and has no short form is left as it is', (
    tester,
  ) async {
    await pump(
      tester,
      width: 300,
      model: const KapyModel(
        kind: KapyModelKind.openRouter,
        id: 'openai/gpt-5.5',
        label: 'GPT',
      ),
    );
    expect(shown(tester), 'Strong');
    expect(cut(tester), isFalse);
  });

  testWidgets('Apple Intelligence is never cut short: where it does not fit '
      'whole, the icon and chevron stand alone, and a screen reader still '
      'hears the name', (tester) async {
    const apple = KapyModel(
      kind: KapyModelKind.device,
      id: 'apple',
      label: 'Apple Intelligence',
    );
    var alone = 0;
    for (final width in [280.0, 300.0, 320.0, 340.0, 400.0]) {
      await pump(tester, width: width, model: apple);
      if (name.evaluate().isEmpty) {
        alone++;
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('kapy-ai-model-button')),
            matching: find.byType(KapyIcon),
          ),
          findsNWidgets(2),
          reason: 'the icon and the chevron at $width',
        );
        expect(
          tester
              .getSemantics(find.byKey(const ValueKey('kapy-ai-model-button')))
              .label,
          'Apple Intelligence',
          reason: 'at $width',
        );
      } else {
        expect(shown(tester), 'Apple Intelligence', reason: 'at $width');
        expect(cut(tester), isFalse, reason: 'at $width');
      }
    }
    expect(alone, greaterThan(0), reason: 'some width is too narrow for it');
    expect(shown(tester), 'Apple Intelligence', reason: 'whole at 400');
  });
}
