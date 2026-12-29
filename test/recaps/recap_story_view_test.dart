import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/recaps/recap_lines.dart';
import 'package:kapy_notes/recaps/recap_record.dart';
import 'package:kapy_notes/recaps/recap_story.dart';
import 'package:kapy_notes/ui/recaps/recap_cards.dart' show RecapPress;
import 'package:kapy_notes/ui/recaps/recap_story_view.dart';
import 'package:material_ui/material_ui.dart';

import 'recap_story_samples.dart';

/// What the viewer handed the app.
class _Calls {
  _Calls(this.credits);

  final int credits;
  var remade = 0;
  final List<RecapNote> saved = [];
  final List<(Uint8List, String)> shared = [];
  final List<KapyChat> pruned = [];

  late final actions = RecapStoryActions(
    saveAsNote: saved.add,
    shareImage: (png, name) async => shared.add((png, name)),
    onRemake: () => remade++,
    remakeCredits: credits,
    onPruned: pruned.add,
  );
}

/// What each kind's cards say first, in order.
const _eyebrows = {
  'month': ['November 2026', 'Days you wrote', 'In November', 'December'],
  'year': [
    'Your year in Kapy Notes',
    'Your year in numbers',
    'Month by month',
    'What your year was about',
    'A few moments',
    'Your line of the year',
    'Into 2027',
  ],
};

final _samples = <String, RecapStory Function()>{
  'month': sampleMonth,
  'year': sampleYear,
};

void main() {
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  /// Lets a tap's or a key's change of card, or the story closing, finish.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
  }

  /// Opens [story] from a page, the way the app does, on a phone unless
  /// [desktop].
  Future<_Calls> open(
    WidgetTester tester,
    RecapStory story, {
    bool desktop = false,
    Size size = const Size(393, 852),
    double text = 1,
    int credits = 0,
  }) async {
    AppPlatform.debugTargetPlatformOverride = desktop
        ? TargetPlatform.macOS
        : TargetPlatform.iOS;
    tester.view
      ..physicalSize = desktop ? const Size(1440, 900) : size
      ..devicePixelRatio = 1
      ..padding = desktop
          ? FakeViewPadding.zero
          : const FakeViewPadding(top: 54, bottom: 34);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final calls = _Calls(credits);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Builder(
          builder: (context) => Center(
            child: GestureDetector(
              onTap: () =>
                  showRecapStory(context, story: story, actions: calls.actions),
              child: const Text('Open recap'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open recap'));
    await settle(tester);
    return calls;
  }

  bool showing(String text) => find.text(text).evaluate().isNotEmpty;

  Future<void> next(WidgetTester tester) async {
    await tester.tapAt(const Offset(300, 160));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tapAt(const Offset(40, 160));
    await settle(tester);
  }

  group('on a phone', () {
    testWidgets('a tap on the right moves on, on the left goes back', (
      tester,
    ) async {
      await open(tester, sampleYear());
      expect(showing('Your year in Kapy Notes'), isTrue);
      await back(tester);
      expect(showing('Your year in Kapy Notes'), isTrue, reason: 'the first');
      await next(tester);
      expect(showing('Your year in numbers'), isTrue);
      expect(showing('Your year in Kapy Notes'), isFalse);
      await back(tester);
      expect(showing('Your year in Kapy Notes'), isTrue);
    });

    testWidgets('each card moves on by itself, and holding one pauses it', (
      tester,
    ) async {
      await open(tester, sampleYear());
      await tester.pump(const Duration(seconds: 7));
      await settle(tester);
      expect(showing('Your year in numbers'), isTrue);
      final hold = await tester.startGesture(const Offset(200, 500));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 10));
      expect(showing('Your year in numbers'), isTrue, reason: 'held');
      await hold.up();
      await tester.pump();
      await tester.pump(const Duration(seconds: 7));
      await settle(tester);
      expect(showing('Month by month'), isTrue);
    });

    testWidgets('the last card stays until it is closed', (tester) async {
      await open(tester, sampleMonth());
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 7));
        await settle(tester);
      }
      expect(showing('December'), isTrue);
      await next(tester);
      expect(showing('December'), isTrue);
    });

    testWidgets('swiping down closes it', (tester) async {
      await open(tester, sampleYear());
      await tester.fling(
        find.byType(RecapStoryView),
        const Offset(0, 300),
        1500,
      );
      await settle(tester);
      expect(find.byType(RecapStoryView), findsNothing);
    });

    testWidgets('a short pull springs back', (tester) async {
      await open(tester, sampleYear());
      await tester.drag(find.byType(RecapStoryView), const Offset(0, 40));
      await settle(tester);
      expect(find.byType(RecapStoryView), findsOneWidget);
    });

    for (final desktop in [false, true]) {
      testWidgets('a title cut short has had all of the row\'s room '
          '(${desktop ? 'desktop' : 'phone'})', (tester) async {
        final story = sampleMonth();
        await open(tester, story, desktop: desktop);
        final title = find.text(story.name);
        expect(
          tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
          isTrue,
          reason: 'the test font is wide enough to cut it',
        );
        expect(
          tester.getTopRight(find.text('Kapy AI')).dx,
          tester
              .getTopLeft(
                find.descendant(
                  of: find.byType(RecapStoryView),
                  matching: find.bySemanticsLabel('Close recap'),
                ),
              )
              .dx,
        );
        expect(
          tester.getTopRight(title).dx + 9,
          tester.getTopLeft(find.text('Kapy AI')).dx,
        );
      });
    }

    testWidgets('✕ closes it', (tester) async {
      await open(tester, sampleYear());
      await tester.tap(find.bySemanticsLabel('Close recap'));
      await settle(tester);
      expect(find.byType(RecapStoryView), findsNothing);
    });

    testWidgets('with reduced motion, nothing moves by itself or fades', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester, sampleYear());
      await tester.pump(const Duration(seconds: 30));
      expect(showing('Your year in Kapy Notes'), isTrue);
      await tester.tapAt(const Offset(300, 160));
      await tester.pump();
      expect(showing('Your year in numbers'), isTrue);
      expect(
        showing('Your year in Kapy Notes'),
        isFalse,
        reason: 'the cards change at once',
      );
    });

    testWidgets('with a screen reader, nothing moves by itself', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final semantics = tester.ensureSemantics();
      await open(tester, sampleYear());
      await tester.pump(const Duration(seconds: 30));
      expect(showing('Your year in Kapy Notes'), isTrue);
      expect(find.bySemanticsLabel(RegExp('^Card 1 of 7')), findsOneWidget);
      expect(find.bySemanticsLabel('Close recap'), findsOneWidget);
      semantics.dispose();
    });
  });

  group('on a desktop', () {
    testWidgets('← and → move, Space pauses, Esc closes', (tester) async {
      await open(tester, sampleYear(), desktop: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
      expect(showing('Your year in numbers'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(tester);
      expect(showing('Your year in Kapy Notes'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump(const Duration(seconds: 20));
      expect(showing('Your year in Kapy Notes'), isTrue, reason: 'paused');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(seconds: 7));
      await settle(tester);
      expect(showing('Your year in numbers'), isTrue, reason: 'playing');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(RecapStoryView), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the side arrows move, and are gone at either end', (
      tester,
    ) async {
      await open(tester, sampleMonth(), desktop: true);
      expect(find.bySemanticsLabel('Previous card'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Next card'));
      await settle(tester);
      expect(showing('Days you wrote'), isTrue);
      await tester.tap(find.bySemanticsLabel('Previous card'));
      await settle(tester);
      expect(showing('November 2026'), isTrue);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.bySemanticsLabel('Next card'));
        await settle(tester);
      }
      expect(showing('December'), isTrue);
      expect(find.bySemanticsLabel('Next card'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the frame is 393 × 740, centred over the dimmed app', (
      tester,
    ) async {
      await open(tester, sampleYear(), desktop: true);
      final frame = find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.constraints?.maxWidth == RecapStoryView.frame.width,
      );
      expect(tester.getSize(frame), RecapStoryView.frame);
      expect(tester.getCenter(frame).dx, 720);
      expect(find.textContaining('Esc to close'), findsOneWidget);
      final barrier = tester.widget<ModalBarrier>(
        find.byType(ModalBarrier).last,
      );
      expect(barrier.color, recapScrim);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('an unfolded phone gets the frame, and keeps its card when it '
        'folds and unfolds with the story open', (tester) async {
      await open(tester, sampleMonth(), size: const Size(466, 678));
      expect(find.bySemanticsLabel('Next card'), findsNothing);
      await next(tester);
      expect(showing('Days you wrote'), isTrue);
      final state = tester.state(find.byType(RecapStoryView));

      tester.view
        ..physicalSize = const Size(951, 669)
        ..padding = const FakeViewPadding(right: 84, bottom: 34);
      await settle(tester);
      expect(tester.state(find.byType(RecapStoryView)), same(state));
      expect(showing('Days you wrote'), isTrue);
      expect(find.bySemanticsLabel('Next card'), findsOneWidget);

      tester.view
        ..physicalSize = const Size(466, 678)
        ..padding = const FakeViewPadding(top: 54, bottom: 34);
      await settle(tester);
      expect(tester.state(find.byType(RecapStoryView)), same(state));
      expect(showing('Days you wrote'), isTrue);
      expect(find.bySemanticsLabel('Next card'), findsNothing);
    });

    testWidgets('a tap beside the frame closes it on an unfolded phone', (
      tester,
    ) async {
      await open(tester, sampleYear(), size: const Size(951, 669));
      expect(find.bySemanticsLabel('Next card'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.byType(RecapStoryView), findsNothing);
    });

    for (final (name, size) in [
      ('a 7 inch tablet', const Size(600, 960)),
      ('an iPad mini', const Size(744, 1133)),
      ('a 10 inch Android tablet', const Size(800, 1280)),
      ('an iPad 13 inch', const Size(1032, 1376)),
      ('an iPad 13 inch on its side', const Size(1376, 1032)),
    ]) {
      testWidgets('$name gets the centred frame, not the phone page', (
        tester,
      ) async {
        await open(tester, sampleMonth(), size: size);
        final frame = find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.constraints?.maxWidth == RecapStoryView.frame.width,
        );
        expect(find.bySemanticsLabel('Next card'), findsOneWidget);
        expect(tester.getSize(frame), RecapStoryView.frame);
        expect(tester.getCenter(frame).dx, size.width / 2);
        expect(tester.getRect(frame).top, greaterThan(0));
        expect(tester.getRect(frame).bottom, lessThan(size.height));
      });
    }

    testWidgets('a tablet has no keyboard hint under the frame', (
      tester,
    ) async {
      await open(tester, sampleMonth(), size: const Size(1032, 1376));
      expect(find.bySemanticsLabel('Next card'), findsOneWidget);
      expect(find.textContaining('Esc to close'), findsNothing);
    });

    testWidgets('a tap beside the frame closes it on an iPad', (tester) async {
      await open(tester, sampleYear(), size: const Size(1032, 1376));
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.byType(RecapStoryView), findsNothing);
    });

    for (final (name, size) in [
      ('an iPhone on its side', const Size(874, 402)),
      ('an Android phone on its side', const Size(915, 412)),
    ]) {
      testWidgets('$name keeps the full-screen story', (tester) async {
        await open(tester, sampleMonth(), size: size);
        expect(find.bySemanticsLabel('Next card'), findsNothing);
        expect(tester.getRect(find.byType(RecapStoryView)), Offset.zero & size);
      });
    }

    testWidgets('the cover keeps a duration whole', (tester) async {
      await open(tester, sampleMonth());
      expect(
        find.textContaining('and 3\u00A0h\u00A020 recorded'),
        findsOneWidget,
      );
    });

    testWidgets('the year in numbers keeps hours and minutes whole', (
      tester,
    ) async {
      await open(tester, sampleYear(voiceMinutes: 200));
      await next(tester);
      expect(find.text('3\u00A0h\u00A020'), findsOneWidget);
    });

    testWidgets('Tab keeps the focus in the frame', (tester) async {
      await open(tester, sampleYear(), desktop: true);
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(
          focused?.findAncestorWidgetOfExactType<RecapStoryView>(),
          isNotNull,
          reason: 'Tab $i',
        );
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  group('each kind', () {
    for (final MapEntry(key: kind, value: sample) in _samples.entries) {
      testWidgets('$kind: its cards, in order', (tester) async {
        final story = sample();
        await open(tester, story);
        expect(story.cards.length, _eyebrows[kind]!.length);
        for (final eyebrow in _eyebrows[kind]!) {
          expect(showing(eyebrow), isTrue, reason: eyebrow);
          await next(tester);
        }
        expect(tester.takeException(), isNull);
      });

      for (final (size, text) in [
        (const Size(320, 568), 1.0),
        (const Size(320, 568), 2.0),
        (const Size(393, 852), 3.0),
      ]) {
        testWidgets('$kind: nothing clips at ${text}x text on a '
            '${size.width.round()} pt phone', (tester) async {
          final story = sample();
          await open(tester, story, size: size, text: text);
          for (var i = 0; i < story.cards.length; i++) {
            expect(tester.takeException(), isNull, reason: 'card ${i + 1}');
            await next(tester);
          }
        });
      }

      testWidgets('$kind: on a desktop too', (tester) async {
        final story = sample();
        await open(tester, story, desktop: true);
        for (var i = 0; i < story.cards.length; i++) {
          expect(showing(_eyebrows[kind]![i]), isTrue);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await settle(tester);
        }
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  });

  group('actions', () {
    testWidgets('Save as note hands over one note with the recap’s words', (
      tester,
    ) async {
      final calls = await open(tester, sampleMonth());
      for (var i = 0; i < 3; i++) {
        await next(tester);
      }
      await tester.tap(find.text('Save as note'));
      await tester.pump();
      final note = calls.saved.single;
      expect(
        note.body,
        startsWith('Recap · November\nA month of small, steady days'),
      );
      expect(note.body, contains('- Call with Arjun: Pricing page is due'));
      expect(note.body, contains('- Send the deck'));
      expect(note.names, ['arjun', 'quote']);
    });

    for (final (credits, label) in [
      (0, 'Remake'),
      (1, 'Remake · 1 credit'),
      (3, 'Remake · 3 credits'),
    ]) {
      testWidgets('with no words left, $label in place of Save as note', (
        tester,
      ) async {
        final year = sampleYear();
        final story = RecapStory(
          record: year.record,
          lines: const RecapLines(),
          done: year.done,
          open: year.open,
          wordsGone: true,
        );
        final calls = await open(
          tester,
          story,
          credits: credits,
          text: credits == 3 ? 3.0 : 1,
        );
        while (!showing('This recap')) {
          expect(tester.takeException(), isNull);
          await next(tester);
        }
        expect(tester.takeException(), isNull, reason: 'nothing clips');
        expect(
          showing(
            'Some notes this recap used are now hidden or deleted, so what '
            'Kapy AI wrote from them was taken out. Remake it from your notes '
            'as they are now.',
          ),
          isTrue,
        );
        expect(showing('Save as note'), isFalse);
        expect(showing('Share as image'), isTrue);
        expect(showing('Into 2027'), isFalse);
        final remake = tester.getRect(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(RecapPress),
          ),
        );
        final share = tester.getRect(
          find.ancestor(
            of: find.text('Share as image'),
            matching: find.byType(RecapPress),
          ),
        );
        expect(remake.width, share.width, reason: 'one width');
        expect(remake.left, share.left);
        expect(remake.bottom, lessThan(share.top), reason: 'Remake first');
        await tester.tap(find.text(label));
        await settle(tester);
        expect(calls.remade, 1);
        expect(find.byType(RecapStoryView), findsNothing);
      });
    }

    testWidgets('a story that left words out hands its chat back, once', (
      tester,
    ) async {
      final year = sampleYear();
      final chat = recapChat(
        null,
        record: year.record,
        answer: 'TITLE: A full year\nNEXT: Pay for it before Friday',
        model: KapyModel.cloud,
        now: DateTime(2026, 11, 20),
      );
      final story = RecapStory(
        record: year.record,
        lines: const RecapLines(title: 'A full year'),
        chat: chat,
        dropped: true,
      );
      final calls = await open(tester, story);
      await next(tester);
      await next(tester);
      final kept = calls.pruned.single;
      expect(kept.id, chat.id);
      expect(recapAnswer(kept), 'TITLE: A full year');
    });

    testWidgets('a story that left nothing out hands nothing back', (
      tester,
    ) async {
      final year = sampleYear();
      final chat = recapChat(
        null,
        record: year.record,
        answer: year.lines.text,
        model: KapyModel.cloud,
        now: DateTime(2026, 11, 20),
      );
      final calls = await open(
        tester,
        RecapStory(record: year.record, lines: year.lines, chat: chat),
      );
      await next(tester);
      expect(calls.pruned, isEmpty);
    });

    testWidgets('with words left, no Remake', (tester) async {
      await open(tester, sampleYear());
      for (var i = 0; i < 6; i++) {
        await next(tester);
      }
      expect(showing('Into 2027'), isTrue);
      expect(showing('Save as note'), isTrue);
      expect(find.textContaining('Remake'), findsNothing);
      expect(find.textContaining('hidden or gone'), findsNothing);
    });

    testWidgets('Share as image draws the card on the device as a PNG', (
      tester,
    ) async {
      final calls = await open(tester, sampleYear());
      for (var i = 0; i < 6; i++) {
        await next(tester);
      }
      await tester.tap(find.text('Share as image'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pump();
      final (png, name) = calls.shared.single;
      expect(name, 'Recap · 2026.png');
      expect(png.take(4), [0x89, 0x50, 0x4E, 0x47]);
    });

    testWidgets('the picture carries the mark at its foot; the viewer never '
        'shows it', (tester) async {
      final semantics = tester.ensureSemantics();
      final calls = await open(tester, sampleYear());
      for (var i = 0; i < 6; i++) {
        await next(tester);
      }
      expect(showing('Into 2027'), isTrue);
      final screen = Offset.zero & const Size(393, 852);
      expect(screen.overlaps(tester.getRect(find.text('Kapy Notes'))), isFalse);
      expect(find.bySemanticsLabel('Kapy Notes'), findsNothing);
      semantics.dispose();

      await tester.tap(find.text('Share as image'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pump();
      final (png, _) = calls.shared.single;
      final (width, height, rgba) = (await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(png);
        final image = (await codec.getNextFrame()).image;
        final bytes = await image.toByteData();
        final size = (image.width, image.height, bytes!);
        image.dispose();
        codec.dispose();
        return size;
      }))!;
      expect((width, height), (786, 1704));
      int pixel(int x, int y) => rgba.getUint32((y * width + x) * 4);
      final surface = pixel(8, height - 8);
      int drawn(Rect r) => [
        for (var y = r.top.toInt() * 2; y < r.bottom.toInt() * 2; y++)
          for (var x = r.left.toInt() * 2; x < r.right.toInt() * 2; x++)
            if (pixel(x, y) != surface) 1,
      ].length;
      expect(drawn(const Rect.fromLTRB(28, 822, 140, 838)), greaterThan(400));
      expect(drawn(const Rect.fromLTRB(0, 838, 393, 852)), 0);
      expect(drawn(const Rect.fromLTRB(180, 822, 393, 838)), 0);
    });
  });

  group('Kapy AI’s words', () {
    final long = List.filled(40, 'very').join(' ');
    RecapStory untrusted() => sampleYear(
      lines: RecapLines(
        title: '**Bold** [a link](https://example.com) <b>html</b> $long',
        topics: [
          (
            name: 'Lisbon',
            line: '[tap me](javascript:alert(1)) \x60code\x60 $long $long',
          ),
        ],
        moments: [
          (month: 6, line: 'Visit https://example.com\u0000 now $long'),
        ],
        line: '# Heading\u202e $long',
        next: '- [ ] **Next** $long',
      ),
    );

    testWidgets('show as plain text: no links, no markdown, no controls', (
      tester,
    ) async {
      await open(tester, untrusted());
      for (var i = 0; i < 7; i++) {
        for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
          text.text.visitChildren((span) {
            expect((span as TextSpan).recognizer, isNull);
            return true;
          });
          final plain = text.text.toPlainText();
          expect(plain, isNot(contains('\u202e')));
          expect(plain, isNot(contains('\u0000')));
        }
        expect(tester.takeException(), isNull);
        if (i == 0) {
          expect(
            find.textContaining('**Bold** [a link](https://example.com)'),
            findsOneWidget,
          );
        }
        if (i == 3) {
          expect(find.textContaining('[tap me](javascript'), findsOneWidget);
        }
        await next(tester);
      }
    });

    testWidgets('long lines are cut short, never past the card', (
      tester,
    ) async {
      await open(tester, untrusted(), size: const Size(320, 568), text: 1.5);
      for (var i = 0; i < 7; i++) {
        expect(tester.takeException(), isNull);
        await next(tester);
      }
    });
  });
}
