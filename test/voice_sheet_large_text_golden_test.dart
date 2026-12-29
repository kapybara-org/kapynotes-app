import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

/// A voice note's sheet on a 360 wide phone with text at 200%: search and
/// Insert at that size on their own line under the switch, and each
/// transcript time on one line.
void main() {
  setUpAll(loadTestFonts);

  testWidgets('the voice note sheet at 200% text on a 360 wide phone', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view
      ..physicalSize = const Size(360, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: VoiceNoteView(
            ref: NoteVoiceRef(
              offset: 0,
              hash: 'standup',
              key: Uint8List(32),
              bytes: 2048,
              durationMs: 754000,
              peaks: Uint8List.fromList(List.filled(100, 128)),
              transcript: VoiceTranscript(
                lang: 'en',
                engine: 'test',
                at: 1,
                segments: const [
                  TranscriptSegment(
                    s: 0,
                    e: 4000,
                    t: 'Quick one before the train.',
                  ),
                  TranscriptSegment(
                    s: 412000,
                    e: 418000,
                    t: 'Book the tickets for Friday morning.',
                  ),
                ],
              ),
            ),
            state: VoiceChipState.done,
            asSheet: true,
            actions: VoiceNoteActions(onInsert: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/voice_sheet_large_text_dark.png'),
    );
  });
}
