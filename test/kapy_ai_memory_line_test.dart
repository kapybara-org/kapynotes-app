import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_memory.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/ai_fakes.dart' show MemoryStore;
import 'fake_kapy_ai.dart';

void main() {
  final at = DateTime(2026, 12, 5, 11);
  final chat = KapyChat(
    id: 'c1',
    title: 'Gunjan',
    createdAt: at,
    updatedAt: at,
    model: FakeKapyAi.appleIntelligence,
    messages: [
      KapyMessage(
        id: 'q1',
        role: KapyRole.user,
        text: 'Remember that Gunjan is my colleague',
        at: at,
      ),
      KapyMessage(
        id: 'a1',
        role: KapyRole.assistant,
        text: 'Got it. I’ll remember that.',
        at: at,
      ),
    ],
  );

  Future<void> pump(WidgetTester tester, FakeKapyAi ai, {bool dark = false}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: dark ? KapyTheme.dark() : KapyTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: ListenableBuilder(
                listenable: ai,
                builder: (context, _) => KapyAiConversation(
                  kapyAi: ai,
                  chat: chat,
                  noteOf: (_) => null,
                  onOpenNote: (_) {},
                  onPickAnother: () {},
                  onManageAccounts: () {},
                  now: at,
                ),
              ),
            ),
          ),
        ),
      );

  for (final dark in [false, true]) {
    testWidgets(
      'the Remembered line sits under the message, and Undo takes it back '
      '(${dark ? 'dark' : 'light'})',
      (tester) async {
        final ai = FakeKapyAi()
          ..memoryNotes['q1'] = const KapyMemoryNote(
            remembered: ['Gunjan is my colleague'],
          );
        await pump(tester, ai, dark: dark);
        final line = find.byKey(const ValueKey('kapy-ai-memory-line'));
        expect(line, findsOneWidget);
        String said() => tester
            .widget<Text>(line)
            .textSpan!
            .toPlainText()
            .replaceAll('\uFFFC', '')
            .trim();
        expect(said(), 'Remembered: Gunjan is my colleague');
        final question = tester.getRect(
          find.text('Remember that Gunjan is my colleague'),
        );
        final answer = tester.getRect(find.text('Got it. I’ll remember that.'));
        final remembered = tester.getRect(line);
        expect(remembered.top, greaterThan(question.bottom));
        expect(remembered.bottom, lessThan(answer.top));
        final undo = find.byKey(const ValueKey('kapy-ai-memory-undo'));
        expect(
          remembered.left,
          greaterThanOrEqualTo(40),
          reason: 'it keeps under the question, inset like its chips',
        );
        expect(
          tester.getRect(undo).right,
          moreOrLessEquals(question.right + 12, epsilon: 1),
          reason: 'Undo ends where the question\'s bubble does',
        );

        await tester.tap(undo);
        await tester.pump();
        expect(ai.calls, contains('undoMemory:q1'));
        expect(said(), 'Not remembered');
        expect(undo, findsNothing);
      },
    );
  }

  testWidgets('no line where nothing was remembered', (tester) async {
    await pump(tester, FakeKapyAi());
    expect(find.byKey(const ValueKey('kapy-ai-memory-line')), findsNothing);
  });

  for (final remembered in [false, true]) {
    testWidgets(
      'the first-use notice says memories go too only when there are some '
      '(${remembered ? 'some' : 'none'})',
      (tester) async {
        final memories = KapyMemories(MemoryStore());
        await memories.load();
        if (remembered) memories.remember('Gunjan is my colleague');
        final ai = FakeKapyAi()..memoryStore = memories;
        for (final pending in const <KapyPending>[
          KapyAccountConsent(KapyAccountKind.claudeCode),
          KapyCloudConsent(),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: KapyTheme.light(),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 360,
                    child: KapyAiNotice(
                      kapyAi: ai,
                      pending: pending,
                      onPickAnother: () {},
                      onManageAccounts: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(
            find.text('What you’ve asked Kapy AI to remember goes with it.'),
            remembered ? findsOneWidget : findsNothing,
          );
        }
      },
    );
  }

  test('the line says what happened in plain words', () {
    expect(
      const KapyMemoryNote(forgot: ['I live in Pune']).line,
      'Forgot: I live in Pune',
    );
    expect(
      const KapyMemoryNote(forgot: ['a', 'b', 'c']).line,
      'Forgot 3 things',
    );
    expect(
      const KapyMemoryNote(
        remembered: ['Keep answers short', 'I live in Pune'],
      ).line,
      'Remembered: Keep answers short; I live in Pune',
    );
    expect(
      const KapyMemoryNote(remembered: ['Keep answers short']).undo.line,
      'Not remembered',
    );
    expect(
      const KapyMemoryNote(forgot: ['I live in Pune']).undo.line,
      'Still remembered',
    );
  });
}
