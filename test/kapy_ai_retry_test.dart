import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// Kapy AI's chat moves: Try again and the versions it leaves, and taking a
/// question back to change and ask again.

final _now = DateTime(2026, 11, 17, 12);

KapyMessage _said(String id, KapyRole role, String text) => KapyMessage(
  id: id,
  role: role,
  text: text,
  at: _now,
  model: role == KapyRole.assistant ? KapyModel.cloud : null,
);

KapyChat _chat(List<KapyMessage> messages) => KapyChat(
  id: 'c1',
  title: 'Lisbon trip',
  createdAt: _now,
  updatedAt: _now,
  model: KapyModel.cloud,
  messages: messages,
);

FakeKapyAi _ai(List<KapyMessage> messages) =>
    FakeKapyAi(pro: true)
      ..set(model: KapyModel.cloud, current: _chat(messages));

Future<KapyAiPanelController> _pump(WidgetTester tester, FakeKapyAi ai) async {
  final controller = KapyAiPanelController()..open();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            height: 700,
            child: KapyAiPanel(
              kapyAi: ai,
              controller: controller,
              noteOf: (_) => null,
              onOpenNote: (_) {},
              onManageAccounts: () {},
              onClose: controller.close,
              now: () => _now,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    AppPlatform.debugTargetPlatformOverride = null;
  });

  testWidgets('Try again sits by the latest answer only, and asks again', (
    tester,
  ) async {
    final ai = _ai([
      _said('q1', KapyRole.user, 'When do we fly?'),
      _said('a1', KapyRole.assistant, 'On 3 May.'),
      _said('q2', KapyRole.user, 'And back?'),
      _said('a2', KapyRole.assistant, 'On 10 May.'),
    ])..retryable.add('a2');
    await _pump(tester, ai);

    expect(find.byKey(const ValueKey('kapy-ai-try-again')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-try-again')));
    expect(ai.calls, contains('tryAgain'));
    expect(find.byKey(const ValueKey('kapy-ai-versions')), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('answers written again show one at a time, the latest first', (
    tester,
  ) async {
    final ai = _ai([
      _said('q1', KapyRole.user, 'When do we fly?'),
      _said('a1', KapyRole.assistant, 'On 3 May.'),
      _said('a2', KapyRole.assistant, 'You fly out on Saturday 3 May.'),
    ])..retryable.add('a2');
    await _pump(tester, ai);

    expect(
      find.text('You fly out on Saturday 3 May.', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('On 3 May.', findRichText: true), findsNothing);
    expect(find.text('2/2'), findsOneWidget);
    expect(find.bySemanticsLabel('Answer 2 of 2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('kapy-ai-version-back')));
    await tester.pump();
    expect(find.text('On 3 May.', findRichText: true), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);

    // A third version brings the latest back on screen.
    ai.set(
      current: _chat([
        ...ai.current!.messages,
        _said('a3', KapyRole.assistant, 'Saturday, 3 May, at 9:40.'),
      ]),
    );
    await tester.pump();
    expect(
      find.text('Saturday, 3 May, at 9:40.', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('3/3'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('a question copies, and goes back to the field to change', (
    tester,
  ) async {
    final ai = _ai([
      _said('q1', KapyRole.user, 'When do we fly?'),
      _said('a1', KapyRole.assistant, 'On 3 May.'),
    ]);
    final controller = await _pump(tester, ai);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(find.text('When do we fly?')));
    await tester.pump();

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    // Beside the question, on its own row, so they take no height.
    final copy = find.byKey(const ValueKey('kapy-ai-question-copy'));
    expect(
      tester.getCenter(copy).dy,
      moreOrLessEquals(
        tester.getCenter(find.text('When do we fly?')).dy,
        epsilon: 1,
      ),
    );
    expect(
      tester.getCenter(copy).dx,
      lessThan(tester.getTopLeft(find.text('When do we fly?')).dx),
    );
    await tester.tap(copy);
    expect(copied, 'When do we fly?');

    await tester.tap(find.byKey(const ValueKey('kapy-ai-question-edit')));
    await tester.pump();
    expect(controller.composer.text, 'When do we fly?');
    expect(controller.composerFocus.hasFocus, isTrue);
    await tester.pump(const Duration(seconds: 3));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('↑ in an empty field takes the last question back', (
    tester,
  ) async {
    final ai = _ai([
      _said('q1', KapyRole.user, 'When do we fly?'),
      _said('a1', KapyRole.assistant, 'On 3 May.'),
      _said('q2', KapyRole.user, 'And back?'),
      _said('a2', KapyRole.assistant, 'On 10 May.'),
    ]);
    final controller = await _pump(tester, ai);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(controller.composer.text, 'And back?');

    // With words in the field, ↑ moves the caret as usual.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(controller.composer.text, 'And back?');
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
}
