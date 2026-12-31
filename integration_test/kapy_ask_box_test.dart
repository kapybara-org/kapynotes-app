// The phone's ask box (KAP-1000 B1) on a real phone or simulator:
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/kapy_ask_box_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// At the phone's own size, safe areas and keyboard, in light and dark, at 1×
// and 2× text, with what the page suggests and with typing, it checks that
// nothing overflows, that Chats, Filter and each suggestion are 44 × 44 pt to a
// finger, and that a
// suggestion and a question each close the box with what to ask. Each state
// is a screenshot in build/screenshots, for a person to look at.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/page_suggestions.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import 'offline_binding.dart';
import 'screenshot.dart';

void main() {
  offlineBinding();

  const suggestions = [
    KapyPageSuggestion(
      'What’s still open from yesterday?',
      KapySuggestionMark.tasks,
    ),
    KapyPageSuggestion(
      'Sum up “Call with Arjun”',
      KapySuggestionMark.note,
      noteId: 'n1',
    ),
    KapyPageSuggestion('Catch me up on this week', KapySuggestionMark.catchUp),
  ];

  for (final dark in [true, false]) {
    final mode = dark ? 'dark' : 'light';
    for (final scale in [1.0, 2.0]) {
      for (final typing in [false, true]) {
        final state = typing ? 'typing' : 'suggestions';
        testWidgets('$state, $mode, at ${scale}x text', (tester) async {
          kapyAiAvailable = true;
          final ai = FakeKapyAi(
            pro: true,
            deviceState: AppPlatform.isAndroid
                ? const DeviceModelState(
                    status: DeviceModelStatus.ready,
                    model: FakeKapyAi.gemma,
                  )
                : const DeviceModelState(
                    status: DeviceModelStatus.builtIn,
                    model: FakeKapyAi.appleIntelligence,
                  ),
          )..set(model: KapyModel.cloud);
          final outcomes = <KapyAskOutcome?>[];
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? KapyTheme.dark() : KapyTheme.light(),
              debugShowCheckedModeBanner: false,
              home: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(
                    body: KapyAskBox(
                      kapyAi: ai,
                      suggestions: suggestions,
                      taskFilter: true,
                      matches: (context, field, matches, pick) => ListView(
                        reverse: true,
                        shrinkWrap: true,
                        children: [
                          ListTile(
                            key: const ValueKey('match'),
                            title: Text('Call with Arjun'),
                            onTap: () => pick('n1'),
                          ),
                        ],
                      ),
                      onDone: outcomes.add,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          if (typing) {
            await tester.enterText(
              find.byKey(const ValueKey('kapy-ask-field')),
              'What did I plan for this week?',
            );
            await tester.pumpAndSettle();
          }
          if (!typing) {
            final targets = [
              find.byKey(const ValueKey('kapy-ask-chats')),
              find.byKey(const ValueKey('kapy-ask-task-filter')),
              for (final suggestion in suggestions)
                find.byKey(ValueKey('kapy-ask-suggestion-${suggestion.text}')),
            ];
            for (final finder in targets) {
              final size = tester.getSize(finder);
              expect(
                size.width >= 44 && size.height >= 44,
                isTrue,
                reason: '$finder',
              );
            }
          }
          expect(tester.takeException(), isNull);
          await screenshot('kapy-ask-box-${scale.toInt()}x-$state-$mode');

          if (typing) {
            await tester.tap(find.byKey(const ValueKey('kapy-ask-send')));
            await tester.pumpAndSettle();
            final asked = outcomes.single! as KapyAskQuestion;
            expect(asked.text, 'What did I plan for this week?');
          } else {
            // At large text with the keyboard up the card scrolls.
            final suggestion = find.byKey(
              ValueKey('kapy-ask-suggestion-${suggestions[1].text}'),
            );
            await tester.ensureVisible(suggestion);
            await tester.pumpAndSettle();
            await tester.tap(suggestion);
            await tester.pumpAndSettle();
            final asked = outcomes.single! as KapyAskQuestion;
            expect(asked.pick, 'n1');
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
