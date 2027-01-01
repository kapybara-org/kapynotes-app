import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_credits.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// The credits ring in Kapy AI's composer: when it shows, how full it is,
/// when it warns, and the card that says what is left.

final _ring = find.byKey(const ValueKey('kapy-ai-credits-ring'));
final _card = find.byKey(const ValueKey('kapy-ai-credits-card'));

CloudUsage _usage(int remaining, {int limit = 500}) => CloudUsage(
  remaining: remaining,
  limit: limit,
  resetsAt: DateTime(2026, 12),
);

void _expectArc(double share, {Color? color}) {
  final arc = find.descendant(of: _ring, matching: find.byType(CustomPaint));
  final pattern = paints..arc(useCenter: false, style: PaintingStyle.stroke);
  if (share > 0) {
    pattern.arc(
      sweepAngle: 1.8 * math.pi * share,
      useCenter: false,
      style: PaintingStyle.stroke,
      color: color,
    );
  } else {
    expect(
      arc,
      isNot(
        paints
          ..arc()
          ..arc(),
      ),
    );
  }
  expect(arc, pattern);
  expect(arc, isNot(paints..circle()));
}

Future<void> _pumpRing(
  WidgetTester tester, {
  required int remaining,
  int limit = 500,
  DateTime? resetsAt,
  VoidCallback? onPlan,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: KapyAiCredits(
            remaining: remaining,
            limit: limit,
            resetsAt: resetsAt,
            onPlan: onPlan,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<(FakeKapyAi, List<String>)> _openPanel(
  WidgetTester tester, {
  FakeKapyAi? ai,
  bool withPlan = true,
}) async {
  final calls = <String>[];
  final fake =
      ai ??
      (FakeKapyAi(pro: true, usage: _usage(450))..set(model: KapyModel.cloud));
  final controller = KapyAiPanelController()..open();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            height: 700,
            child: KapyAiPanel(
              kapyAi: fake,
              controller: controller,
              noteOf: (id) => (title: 'Note $id', archived: false),
              onOpenNote: (_) {},
              onManageAccounts: () {},
              onUpgrade: withPlan ? () async => calls.add('plan') : null,
              onClose: controller.close,
              now: () => DateTime(2026, 11, 19, 12),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (fake, calls);
}

void main() {
  setUpAll(loadTestFonts);

  group('in the composer', () {
    testWidgets('shows for Kapy AI Cloud once the usage is known', (
      tester,
    ) async {
      await _openPanel(tester);
      expect(_ring, findsOneWidget);
      expect(find.text('From 1 credit'), findsOneWidget);
    });

    testWidgets('is hidden for any other model', (tester) async {
      final ai = FakeKapyAi(pro: true, usage: _usage(450))
        ..set(model: FakeKapyAi.gpt);
      await _openPanel(tester, ai: ai);
      expect(_ring, findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-credits')), findsNothing);
    });

    testWidgets('is hidden until the usage is known', (tester) async {
      final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      await _openPanel(tester, ai: ai);
      expect(_ring, findsNothing);
    });

    testWidgets('follows the model picked and the usage after an answer', (
      tester,
    ) async {
      final (ai, _) = await _openPanel(tester);
      _expectArc(0.9);
      ai.set(cloudUsage: _usage(449));
      await tester.pumpAndSettle();
      _expectArc(0.898);
      ai.set(model: FakeKapyAi.gpt);
      await tester.pump();
      expect(_ring, findsNothing);
      ai.set(model: KapyModel.cloud);
      await tester.pump();
      expect(_ring, findsOneWidget);
    });

    testWidgets('at none: an empty ring, with no cost named', (tester) async {
      final ai = FakeKapyAi(pro: true, usage: _usage(0))
        ..set(model: KapyModel.cloud);
      await _openPanel(tester, ai: ai);
      expect(_ring, findsOneWidget);
      _expectArc(0);
      expect(find.byKey(const ValueKey('kapy-ai-credits')), findsNothing);
    });

    testWidgets('opens the plan from its card', (tester) async {
      final (_, calls) = await _openPanel(tester);
      await tester.tap(_ring);
      await tester.pump();
      await tester.tap(find.text('See your plan'));
      await tester.pump();
      expect(calls, ['plan']);
      expect(_card, findsNothing);
    });

    testWidgets('has no plan link where there is no plan to open', (
      tester,
    ) async {
      await _openPanel(tester, withPlan: false);
      await tester.tap(_ring);
      await tester.pump();
      expect(_card, findsOneWidget);
      expect(find.text('See your plan'), findsNothing);
    });

    testWidgets('keeps the model and Ask buttons where they were', (
      tester,
    ) async {
      await _openPanel(tester);
      final ring = tester.getRect(_ring);
      final send = tester.getRect(find.byKey(const ValueKey('kapy-ai-send')));
      final model = tester.getRect(
        find.byKey(const ValueKey('kapy-ai-model-button')),
      );
      expect(ring.right, lessThanOrEqualTo(send.left));
      expect(ring.left, greaterThanOrEqualTo(model.right));
      expect(ring.center.dy, closeTo(send.center.dy, 0.5));
    });
  });

  group('the ring', () {
    testWidgets('fills with the share that is left', (tester) async {
      await _pumpRing(tester, remaining: 125);
      _expectArc(0.25);
      await _pumpRing(tester, remaining: 500);
      _expectArc(1);
      await _pumpRing(tester, remaining: 600);
      _expectArc(1);
    });

    testWidgets('turns to the warm colour in the last tenth', (tester) async {
      final palette = KapyTheme.light().extension<CalcPalette>()!;
      await _pumpRing(tester, remaining: 51);
      _expectArc(51 / 500, color: palette.textSecondary);
      await _pumpRing(tester, remaining: 50);
      _expectArc(0.1, color: palette.clay);
      await _pumpRing(tester, remaining: 1);
      _expectArc(1 / 500, color: palette.clay);
    });

    testWidgets('empty at none, and not warm', (tester) async {
      await _pumpRing(tester, remaining: 0);
      _expectArc(0);
      expect(
        _ring,
        isNot(
          paints..arc(color: KapyTheme.light().extension<CalcPalette>()!.clay),
        ),
      );
    });

    testWidgets('is 14 px', (tester) async {
      await _pumpRing(tester, remaining: 100);
      expect(
        tester.getSize(
          find.descendant(of: _ring, matching: find.byType(CustomPaint)).first,
        ),
        const Size.square(14),
      );
    });

    testWidgets('says what is left to a screen reader', (tester) async {
      await _pumpRing(tester, remaining: 450);
      expect(
        find.bySemanticsLabel('450 of 500 credits left this month'),
        findsOneWidget,
      );
    });
  });

  group('the card', () {
    testWidgets('on a tap: the count, and when it renews', (tester) async {
      await _pumpRing(tester, remaining: 450, resetsAt: DateTime(2026, 1, 1));
      expect(_card, findsNothing);
      await tester.tap(_ring);
      await tester.pump();
      expect(find.text('450 of 500 credits left this month'), findsOneWidget);
      expect(find.text('Renews 1 Jan'), findsOneWidget);
    });

    testWidgets('names no date the server did not give', (tester) async {
      await _pumpRing(tester, remaining: 450);
      await tester.tap(_ring);
      await tester.pump();
      expect(find.text('450 of 500 credits left this month'), findsOneWidget);
      expect(find.textContaining('Renews'), findsNothing);
    });

    testWidgets('at none: says there are none left this month', (tester) async {
      await _pumpRing(tester, remaining: 0, resetsAt: DateTime(2026, 12, 1));
      await tester.tap(_ring);
      await tester.pump();
      expect(find.text('No credits left this month'), findsOneWidget);
      expect(find.text('Renews 1 Dec'), findsOneWidget);
    });

    testWidgets('closes on a tap anywhere else', (tester) async {
      await _pumpRing(tester, remaining: 450);
      await tester.tap(_ring);
      await tester.pump();
      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      expect(_card, findsNothing);
    });

    testWidgets('opens on hover, stays while the pointer is on it', (
      tester,
    ) async {
      var plan = 0;
      await _pumpRing(tester, remaining: 450, onPlan: () => plan++);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(1, 1));
      await mouse.moveTo(tester.getCenter(_ring));
      await tester.pump();
      expect(_card, findsOneWidget);

      await mouse.moveTo(tester.getCenter(find.text('See your plan')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_card, findsOneWidget);
      await mouse.down(tester.getCenter(find.text('See your plan')));
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(plan, 1);
      expect(_card, findsNothing);
    });

    testWidgets('closes when the pointer leaves', (tester) async {
      await _pumpRing(tester, remaining: 450);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(_ring));
      await mouse.moveTo(tester.getCenter(_ring) + const Offset(1, 0));
      await tester.pump();
      expect(_card, findsOneWidget);
      await mouse.moveTo(const Offset(10, 10));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_card, findsNothing);
    });
  });
}
