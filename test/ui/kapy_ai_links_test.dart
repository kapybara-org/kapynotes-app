import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/meeting_brief.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_links.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_markdown.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import '../fake_kapy_ai.dart';
import '../test_fonts.dart';

/// A "Get me ready" answer (V10): its meeting, notes and tasks as links in
/// its words, and under it what it read and Meeting note, in place of the
/// notes box every other answer keeps.
void main() {
  setUpAll(loadTestFonts);

  final now = DateTime(2026, 12, 10, 10, 30);
  const meeting = KapyLink(KapyLinkKind.meeting, 'key', 'Pricing review');
  const note = KapyLink(KapyLinkKind.note, 'n1', 'Pricing notes');
  const task = KapyLink(KapyLinkKind.task, 't1', 'Send the deck');

  KapyMessage answer(String id, String text) => KapyMessage(
    id: id,
    role: KapyRole.assistant,
    text: text,
    at: now,
    model: KapyModel.cloud,
    matching: 1,
    read: [
      KapyNoteRef(
        noteId: 'n1',
        title: 'Pricing notes',
        edited: DateTime(2026, 12, 3),
      ),
    ],
  );

  late List<String> opened;
  late bool hasNote;

  Future<void> pump(
    WidgetTester tester,
    FakeKapyAi ai, {
    Brightness brightness = Brightness.dark,
  }) async {
    opened = [];
    tester.view.physicalSize = const Size(420, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = KapyAiPanelController()..open();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 700,
              child: KapyLinkScope(
                open: (link) => opened.add('${link.kind.name}:${link.id}'),
                meetingNote: (link) => opened.add('note-of:${link.id}'),
                hasMeetingNote: (_) => hasNote,
                child: KapyAiPanel(
                  kapyAi: ai,
                  controller: controller,
                  noteOf: (id) => id == 'n1'
                      ? (title: 'Pricing notes', archived: false)
                      : null,
                  onOpenNote: (id) => opened.add('box:$id'),
                  onManageAccounts: () {},
                  onClose: controller.close,
                  now: () => now,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  FakeKapyAi aiWith(KapyMessage reply, {List<KapyLink>? links}) {
    final ai = FakeKapyAi(pro: true)
      ..set(
        model: KapyModel.cloud,
        current: KapyChat(
          id: 'c1',
          title: 'Pricing review',
          createdAt: now,
          updatedAt: now,
          model: KapyModel.cloud,
          messages: [
            KapyMessage(
              id: 'q',
              role: KapyRole.user,
              text: 'Get me ready for the pricing review',
              at: now,
            ),
            reply,
          ],
        ),
      );
    if (links != null) ai.links[reply.id] = links;
    return ai;
  }

  const said =
      'Your Pricing review is at 11:00. In Pricing notes you left '
      'Send the deck open.';

  testWidgets('a meeting answer names its links and says what it read, '
      'with no notes box', (tester) async {
    hasNote = false;
    await pump(
      tester,
      aiWith(answer('a', said), links: const [meeting, note, task]),
    );
    expect(find.byKey(const ValueKey('kapy-ai-read-n1')), findsNothing);
    expect(find.text('Read your calendar, 1 note and 1 task'), findsOneWidget);
    expect(find.text('Meeting note'), findsOneWidget);

    for (final name in ['Pricing review', 'Pricing notes', 'Send the deck']) {
      await tester.tapOnText(find.textRange.ofSubstring(name));
      await tester.pump();
    }
    expect(opened, ['meeting:key', 'note:n1', 'task:t1']);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-meeting-note')));
    await tester.pump();
    expect(opened.last, 'note-of:key');
  });

  testWidgets('once the meeting has its note, the button opens it', (
    tester,
  ) async {
    hasNote = true;
    await pump(tester, aiWith(answer('a', said), links: const [meeting]));
    expect(find.text('Open note'), findsOneWidget);
    expect(find.text('Meeting note'), findsNothing);
    expect(find.text('Read your calendar and 1 note'), findsOneWidget);
  });

  testWidgets('any other answer keeps its notes box and links nothing', (
    tester,
  ) async {
    hasNote = false;
    await pump(tester, aiWith(answer('a', said)));
    expect(find.byKey(const ValueKey('kapy-ai-read-n1')), findsOneWidget);
    expect(find.byKey(const ValueKey('kapy-ai-meeting-read')), findsNothing);
    final spans = <InlineSpan>[];
    for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
      text.text.visitChildren((span) {
        if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
          spans.add(span);
        }
        return true;
      });
    }
    expect(spans, isEmpty);
  });

  group('names in an answer', () {
    const short = KapyLink(KapyLinkKind.note, 'n2', 'Al');
    const text = 'Al moved the Pricing review to 11:00.';

    Future<List<String>> linked(
      WidgetTester tester, {
      bool streaming = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: KapyAiMarkdown(
              text,
              sources: text,
              streaming: streaming,
              links: const [short, meeting],
              onLink: (_) {},
            ),
          ),
        ),
      );
      final names = <String>[];
      for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
            names.add(span.text!);
          }
          return true;
        });
      }
      return names;
    }

    testWidgets('a name shorter than 3 characters is never linked', (
      tester,
    ) async {
      expect(await linked(tester), ['Pricing review']);
    });

    testWidgets('nothing is linked while the answer is still coming', (
      tester,
    ) async {
      expect(await linked(tester, streaming: true), isEmpty);
    });
  });

  test('the read line counts what it read in plain words', () {
    expect(meetingReadLine(notes: 0, tasks: 0), 'Read your calendar');
    expect(
      meetingReadLine(notes: 2, tasks: 0),
      'Read your calendar and 2 notes',
    );
    expect(
      meetingReadLine(notes: 1, tasks: 3),
      'Read your calendar, 1 note and 3 tasks',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('golden: a Get me ready answer, ${brightness.name}', (
      tester,
    ) async {
      hasNote = false;
      await pump(
        tester,
        aiWith(answer('a', said), links: const [meeting, note, task]),
        brightness: brightness,
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/kapy_ai_get_me_ready_${brightness.name}.png',
        ),
      );
    });
  }
}
