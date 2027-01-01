import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_mentions.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/dictation_test.dart' show FakeMicrophone, FakeTranscriber;
import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

final _today = DateTime(2026, 12, 5);
final _field = find.byKey(const ValueKey('kapy-ai-field'));
final _card = find.byKey(const ValueKey('kapy-ai-composer-card'));

Future<FakeKapyAi> _pump(
  WidgetTester tester, {
  required TargetPlatform platform,
  required Size size,
  KapyModel model = KapyModel.cloud,
  DictationController? mic,
  VoidCallback? onCall,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  addTearDown(tester.view.reset);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final ai = FakeKapyAi(
    pro: true,
    usage: CloudUsage(remaining: 450, limit: 500, resetsAt: DateTime(2026, 12)),
  )..set(model: model);
  final controller = KapyAiPanelController()..open();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(
            width: 380,
            height: 600,
            child: KapyAiPanel(
              kapyAi: ai,
              dictation: mic,
              onTalk: onCall == null ? null : (_) => onCall(),
              controller: controller,
              noteOf: (id) => (title: 'Note $id', archived: false),
              onOpenNote: (_) {},
              onManageAccounts: () {},
              onClose: controller.close,
              now: () => DateTime(2026, 12, 5, 12),
              mentionPlace: () => KapyMentionPlace(
                notes: [
                  Note(
                    id: 'a',
                    body: 'Trip',
                    createdAt: _today,
                    updatedAt: _today,
                  ),
                ],
                today: _today,
                notesOnDay: (_) => const [],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  return ai;
}

Key _key(String name) => ValueKey(name);

bool _hits(WidgetTester tester, Finder control, Offset at) {
  final result = HitTestResult();
  tester.binding.hitTestInView(result, at, tester.view.viewId);
  final target = tester.renderObject(control);
  return result.path.any((entry) => entry.target == target);
}

const _probe = 0.1;

/// The area a touch lands on the control in, found by walking out from its
/// centre in steps of [_probe] until a touch no longer reaches it.
Rect _area(WidgetTester tester, Finder control) {
  final centre = tester.getCenter(control);
  double walk(Offset step) {
    var from = 0.0;
    while (from < 80 &&
        _hits(tester, control, centre + step * (from + _probe))) {
      from += _probe;
    }
    return from + _probe / 2;
  }

  return Rect.fromLTRB(
    centre.dx - walk(const Offset(-1, 0)),
    centre.dy - walk(const Offset(0, -1)),
    centre.dx + walk(const Offset(1, 0)),
    centre.dy + walk(const Offset(0, 1)),
  );
}

const _sideways = Size(844, 390);
const _tablet = Size(1024, 768);

void main() {
  setUpAll(loadTestFonts);

  testWidgets('Call, Ask and Stop share one target, away from dictation', (
    tester,
  ) async {
    final dictation = DictationController(
      recorder: FakeMicrophone.new,
      device: FakeTranscriber('device'),
    );
    addTearDown(dictation.dispose);
    var calls = 0;
    final ai = await _pump(
      tester,
      platform: TargetPlatform.iOS,
      size: const Size(320, 568),
      mic: dictation,
      onCall: () => calls++,
    );
    final mic = find.byKey(_key('dictation-mic'));
    final add = find.byKey(_key('kapy-ai-add'));
    final ring = find.byKey(_key('kapy-ai-credits-ring'));
    final call = find.byKey(_key('kapy-talk'));
    final position = tester.getCenter(call);
    final input = tester.getCenter(mic);
    expect(input.dx - tester.getCenter(add).dx, 44);
    expect(tester.getCenter(ring).dx, greaterThan(input.dx + 44));
    expect(position.dx - tester.getCenter(ring).dx, 44);
    for (final control in [mic, add, ring, call]) {
      final area = _area(tester, control);
      expect(area.width, closeTo(44, 0.2), reason: '$control');
      expect(area.height, closeTo(44, 0.2), reason: '$control');
    }
    await tester.tapAt(position + const Offset(21, 0));
    expect(calls, 1);
    await tester.enterText(_field, 'Tomorrow');
    await tester.pump();
    expect(tester.getCenter(find.byKey(_key('kapy-ai-send'))), position);
    expect(tester.getCenter(mic), input);
    await tester.enterText(_field, '');
    ai.writing = (chatId: 'c', text: 'Answering');
    ai.set(answering: true);
    await tester.pump();
    expect(tester.getCenter(find.byKey(_key('kapy-ai-stop'))), position);
    expect(tester.getCenter(mic), input);
  });

  testWidgets(
    'a small phone keeps the credit card and menu above the keyboard',
    (tester) async {
      const size = Size(320, 568);
      await _pump(tester, platform: TargetPlatform.iOS, size: size);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_key('kapy-ai-credits-ring')));
      await tester.pumpAndSettle();
      final card = tester.getRect(find.byKey(_key('kapy-ai-credits-card')));
      expect(card.left, greaterThanOrEqualTo(8));
      expect(card.right, lessThanOrEqualTo(size.width));
      expect(card.bottom, lessThan(size.height - 240));
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_key('kapy-ai-add')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(_key('kapy-context-menu')));
      expect(menu.top, greaterThanOrEqualTo(0));
      expect(menu.bottom, lessThan(size.height - 240));
      final model = find.byKey(_key('kapy-ai-add-model'));
      await tester.ensureVisible(model);
      await tester.pumpAndSettle();
      expect(model.hitTestable(), findsOneWidget);
    },
  );

  for (final (name, size) in [
    ('a phone on its side', _sideways),
    ('a tablet', _tablet),
  ]) {
    group('on $name', () {
      testWidgets('every control takes a 44 pt touch, drawn at 28', (
        tester,
      ) async {
        await _pump(tester, platform: TargetPlatform.iOS, size: size);
        final model = find.byKey(_key('kapy-ai-model-button'));
        final add = find.byKey(_key('kapy-ai-add'));
        final send = find.byKey(_key('kapy-ai-send'));
        expect(tester.getSize(add), const Size(28, 28));
        expect(tester.getSize(send), const Size(28, 28));
        if (size == _tablet) {
          expect(tester.getSize(model).height, lessThanOrEqualTo(28));
        } else {
          expect(model, findsNothing);
          expect(find.text('From 1 credit'), findsNothing);
          expect(find.byKey(_key('kapy-ai-attach')), findsNothing);
        }
        for (final control in [if (size == _tablet) model, add, send]) {
          final area = _area(tester, control);
          expect(
            area.width,
            greaterThanOrEqualTo(44 - _probe),
            reason: '$control',
          );
          expect(
            area.height,
            greaterThanOrEqualTo(44 - _probe),
            reason: '$control',
          );
        }
        final ring = _area(tester, find.byKey(_key('kapy-ai-credits-ring')));
        expect(ring.height, greaterThanOrEqualTo(44 - _probe));
        expect(
          ring.width,
          greaterThanOrEqualTo((size == _tablet ? 36 : 44) - _probe),
        );
      });

      testWidgets('Stop takes the same 44 pt as Ask', (tester) async {
        final ai = await _pump(
          tester,
          platform: TargetPlatform.iOS,
          size: size,
        );
        ai.writing = (chatId: 'c', text: 'Working on it');
        ai.set(answering: true);
        await tester.pump();
        final area = _area(tester, find.byKey(_key('kapy-ai-stop')));
        expect(area.width, greaterThanOrEqualTo(44 - _probe));
        expect(area.height, greaterThanOrEqualTo(44 - _probe));
      });

      testWidgets(
        "no two areas overlap, and none covers a neighbour's centre",
        (tester) async {
          await _pump(tester, platform: TargetPlatform.iOS, size: size);
          final controls = [
            for (final name in [
              if (size == _tablet) 'kapy-ai-model-button',
              'kapy-ai-add',
              'kapy-ai-send',
              'kapy-ai-credits-ring',
            ])
              find.byKey(_key(name)),
          ];
          for (final control in controls) {
            final area = _area(tester, control);
            for (final other in controls) {
              if (other == control) continue;
              expect(
                area.deflate(0.5).overlaps(_area(tester, other).deflate(0.5)),
                isFalse,
                reason: '$control and $other',
              );
              expect(
                area.contains(tester.getCenter(other)),
                isFalse,
                reason: '$control covers $other',
              );
            }
          }
        },
      );

      testWidgets('a tap in the reach, beside the drawing, lands', (
        tester,
      ) async {
        final ai = await _pump(
          tester,
          platform: TargetPlatform.iOS,
          size: size,
        );
        await tester.tap(_field);
        await tester.enterText(_field, 'Hello');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        final send = tester.getRect(find.byKey(_key('kapy-ai-send')));
        await tester.tapAt(Offset(send.right + 7, send.bottom + 7));
        await tester.pump();
        expect(ai.calls, ['ask:Hello:']);
      });

      testWidgets('is as tall as it was, 74', (tester) async {
        await _pump(tester, platform: TargetPlatform.iOS, size: size);
        expect(tester.getSize(_card).height, 74);
      });
    });
  }

  group('with a pointer', () {
    testWidgets('keeps the 74 px composer and the drawn hit areas', (
      tester,
    ) async {
      await _pump(tester, platform: TargetPlatform.macOS, size: _tablet);
      expect(tester.getSize(_card).height, 74);
      for (final name in ['kapy-ai-add', 'kapy-ai-send']) {
        final control = find.byKey(_key(name));
        expect(
          _area(tester, control).size,
          within(distance: _probe, from: const Size(28, 28)),
          reason: name,
        );
      }
    });
  });
}
