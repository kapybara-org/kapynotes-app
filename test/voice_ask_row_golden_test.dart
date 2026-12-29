import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/voice_note_ask.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart' show kapyAiPanelWidth;
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'post_marks.dart';
import 'test_fonts.dart';

/// The voice note's Ask row on a desktop, at the start of its pills, among
/// them and at the end, where the fade shows on the side that has more.
void main() {
  setUpAll(loadTestFonts);

  final ref = NoteVoiceRef(
    offset: 0,
    hash: 'pricing-call',
    key: Uint8List(32),
    bytes: 2048,
    durationMs: 123000,
    peaks: Uint8List.fromList(List.filled(100, 128)),
    transcript: VoiceTranscript(
      lang: 'hi',
      engine: 'test',
      at: 1,
      speakers: const {0: 'Me', 1: 'Arjun'},
      segments: const [
        TranscriptSegment(
          s: 0,
          e: 4000,
          t: 'Thanks for jumping on before Friday.',
          speaker: 0,
        ),
        TranscriptSegment(
          s: 8000,
          e: 14000,
          t: 'The annual plan goes first, with the monthly price underneath.',
          speaker: 1,
        ),
      ],
    ),
    summary: VoiceSummary(
      engine: 'test',
      at: 1,
      title: 'Pricing page plan',
      points: const ['Show the annual plan first.'],
    ),
  );

  for (final (name, theme) in <(String, ThemeData Function())>[
    ('light', KapyTheme.light),
    ('dark', KapyTheme.dark),
  ]) {
    for (final (where, fraction) in [
      ('start', 0.0),
      ('middle', 0.5),
      ('end', 1.0),
    ]) {
      testWidgets('the Ask row at its $where, $name', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view
          ..physicalSize = const Size(560, 420)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme(),
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              // As wide as the panel beside the note it is in.
              body: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: kapyAiPanelWidth - WindowPane.inset,
                  child: VoiceNoteView(
                    ref: ref,
                    state: VoiceChipState.done,
                    asSheet: false,
                    actions: VoiceNoteActions(
                      ask: VoiceAskActions(
                        kapyAi: FakeKapyAi(pro: true),
                        noteId: 'note-1',
                        hidden: false,
                        onManageAccounts: () {},
                        onSignIn: () {},
                        onUpgrade: () async {},
                      ),
                      onRewrite: (_, {post}) async => '',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final row = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byKey(const ValueKey('voice-ask-starters')),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        row.jumpTo(row.maxScrollExtent * fraction);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/voice_ask_row_${where}_$name.png'),
        );
      });
    }

    testWidgets("a recording's post and its way out, $name", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view
        ..physicalSize = const Size(560, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: kapyAiPanelWidth - WindowPane.inset,
                child: VoiceNoteView(
                  ref: ref,
                  state: VoiceChipState.done,
                  asSheet: false,
                  actions: VoiceNoteActions(
                    ask: VoiceAskActions(
                      kapyAi: FakeKapyAi(pro: true),
                      noteId: 'note-1',
                      hidden: false,
                      onManageAccounts: () {},
                      onSignIn: () {},
                      onUpgrade: () async {},
                    ),
                    onInsert: (_) {},
                    onChanged: (_) {},
                    onRewrite: (_, {post}) async =>
                        'The annual plan goes first, with the monthly price '
                        'underneath. Our biggest launch of the year.',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final make = find.byKey(const ValueKey('voice-ask-make-post'));
      await tester.ensureVisible(make);
      await tester.pumpAndSettle();
      await tester.tap(make);
      await tester.pumpAndSettle();
      expect(find.text('Open LinkedIn'), findsOneWidget);
      await loadPostMarks(tester, find.byType(VoiceNoteView));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/voice_ask_post_$name.png'),
      );
    });
  }
}
