import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/haptics.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_chats.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'support/haptics.dart';

final _now = DateTime(2026, 11, 19, 9);

void main() {
  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    Haptics.on = true;
    AppPlatform.debugTargetPlatformOverride = null;
  });

  Future<void> hold(WidgetTester tester) async {
    final ai = FakeKapyAi(
      chatList: [
        KapyChat(
          id: 'a',
          title: 'Trip budget',
          createdAt: _now,
          updatedAt: _now,
          model: KapyModel.cloud,
          messages: const [],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: KapyAiChats(kapyAi: ai, now: _now, onOpened: () {}),
        ),
      ),
    );
    await tester.longPress(find.text('Trip budget'));
    await tester.pumpAndSettle();
  }

  testWidgets('a held chat buzzes once on an Android phone', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    final played = listenForHaptics(busy: false);
    await hold(tester);
    expect(played, [Felt.longPress]);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('with Touch feedback off, a held chat is still', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    Haptics.on = false;
    final played = listenForHaptics(busy: false);
    await hold(tester);
    expect(played, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('during a call, a held chat is still', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    final played = listenForHaptics(busy: true);
    await hold(tester);
    expect(played, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
