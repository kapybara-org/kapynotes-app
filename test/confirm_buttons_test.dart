import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/sharing_sheet.dart';
import 'package:kapy_notes/ui/tonal_button.dart';
import 'package:material_ui/material_ui.dart';

import 'support/confirm_buttons.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Future<bool?> ask(WidgetTester tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bool? answer;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await askFirst(
              context,
              title: 'Leave “Packing list”?',
              body: 'You stop seeing Priya’s changes. Priya keeps the note.',
              action: 'Leave',
            ),
            child: const Text('Ask'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    return answer;
  }

  group('a sharing question on a Mac or a PC', () {
    testWidgets('fills its answer in the accent and leaves Cancel as text', (
      tester,
    ) async {
      await ask(tester);
      final cancel = find.byKey(const ValueKey('sharing-ask-cancel'));
      final answer = find.byKey(const ValueKey('sharing-ask-ok'));
      expect(tester.widget(cancel), isA<QuietTextButton>());
      expect(tester.widget(answer), isA<FilledButton>());
      final context = tester.element(answer);
      // Cancel's words are the text's own ink: the answer alone is coloured.
      final cancelStyle = tester
          .widget<TextButton>(
            find.descendant(of: cancel, matching: find.byType(TextButton)),
          )
          .style!;
      expect(
        cancelStyle.foregroundColor!.resolve({}),
        context.palette.textPrimary,
      );
      expect(fillOf(answer), context.palette.accentFill);
      expect(
        fillOf(answer),
        isNot(Theme.of(context).colorScheme.error),
        reason: 'no sharing action takes the warning colour',
      );
    });

    testWidgets('answers true when the answer is tapped, and null on Cancel', (
      tester,
    ) async {
      bool? answer;
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answer = await askFirst(
                context,
                title: 'Block Priya?',
                body: 'They can’t invite you again.',
                action: 'Block',
              ),
              child: const Text('Ask'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sharing-ask-cancel')));
      await tester.pumpAndSettle();
      expect(answer, isNull);
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sharing-ask-ok')));
      await tester.pumpAndSettle();
      expect(answer, isTrue);
    });
  });
}
