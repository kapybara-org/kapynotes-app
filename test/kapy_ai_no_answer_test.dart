import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// A question nothing answered says so under itself, so a chat reopened
/// after its error card went reads as what it is.

final _at = DateTime(2026, 12, 6, 14);

KapyMessage _asked(String id, String text) =>
    KapyMessage(id: id, role: KapyRole.user, text: text, at: _at);

KapyMessage _answered(String id, String text) => KapyMessage(
  id: id,
  role: KapyRole.assistant,
  text: text,
  at: _at,
  model: KapyModel.cloud,
);

KapyChat _chat(List<KapyMessage> messages) => KapyChat(
  id: 'c1',
  title: 'Trip',
  createdAt: _at,
  updatedAt: _at,
  model: KapyModel.cloud,
  messages: messages,
);

final _line = find.byKey(const ValueKey('kapy-ai-no-answer'));

Future<void> _pump(
  WidgetTester tester,
  FakeKapyAi ai,
  List<KapyMessage> messages, {
  bool dark = false,
}) => tester.pumpWidget(
  MaterialApp(
    theme: dark ? KapyTheme.dark() : KapyTheme.light(),
    home: Scaffold(
      body: SizedBox(
        width: 360,
        height: 700,
        child: ListenableBuilder(
          listenable: ai,
          builder: (context, _) => KapyAiConversation(
            kapyAi: ai,
            chat: _chat(messages),
            noteOf: (_) => null,
            onOpenNote: (_) {},
            onPickAnother: () {},
            onManageAccounts: () {},
            now: _at,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  setUpAll(loadTestFonts);

  for (final dark in [false, true]) {
    testWidgets('a question with no reply says No answer, under the question '
        '(${dark ? 'dark' : 'light'})', (tester) async {
      final ai = FakeKapyAi(pro: true);
      await _pump(tester, ai, [
        _asked('q1', 'What is my budget?'),
        _asked('q2', 'And the flights?'),
        _answered('a2', 'About 420.'),
        _asked('q3', 'Anything else?'),
      ], dark: dark);

      expect(_line, findsNWidgets(2));
      final first = tester.getRect(find.text('What is my budget?'));
      final second = tester.getRect(_line.first);
      expect(second.top, greaterThan(first.bottom));
      expect(second.right, closeTo(first.right, 24));
      expect(
        tester.getRect(_line.last).top,
        greaterThan(tester.getRect(find.text('Anything else?')).bottom),
      );
      expect(find.text('No answer'), findsNWidgets(2));
    });
  }

  testWidgets('an answered question has no line', (tester) async {
    await _pump(tester, FakeKapyAi(pro: true), [
      _asked('q1', 'What is my budget?'),
      _answered('a1', 'About 420.'),
    ]);
    expect(_line, findsNothing);
  });

  testWidgets('the last question waits for its answer or its card', (
    tester,
  ) async {
    final ai = FakeKapyAi(pro: true)..set(answering: true);
    await _pump(tester, ai, [_asked('q1', 'What is my budget?')]);
    expect(_line, findsNothing);

    ai.set(answering: false, pending: const KapyFailed('It did not work.'));
    await tester.pump();
    expect(_line, findsNothing);
    expect(find.text('It did not work.'), findsOneWidget);

    ai.set(clearPending: true);
    await tester.pump();
    expect(_line, findsOneWidget);
  });

  testWidgets('a question the memory line answers has no line', (tester) async {
    final ai = FakeKapyAi(pro: true)
      ..memoryNotes['q1'] = const KapyMemoryNote(
        remembered: ['Gunjan is my colleague'],
      );
    await _pump(tester, ai, [
      _asked('q1', 'Remember that Gunjan is my colleague'),
    ]);
    expect(_line, findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-memory-line')), findsOneWidget);
  });
}
