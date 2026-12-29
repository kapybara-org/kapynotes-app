import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_calc.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:kapy_notes/ui/editor/file_chip.dart';
import 'package:kapy_notes/ui/editor/results_gutter.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_markdown.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_media.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/tasks/task_marks.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// Kapy AI's answers as they are written and once they are: every block a
/// rich answer has, nothing raw while it arrives, Stop, Copy and Add to note.

final _now = DateTime(2026, 11, 17, 12);

const _rich = '''## Lisbon trip budget

You have set aside **€1,240** in all. The flights are booked; the hotel is *not yet*.

| Item | Where | Cost |
| :--- | :--- | ---: |
| Flights | Lisbon flights | €620 |
| Hotel, 3 nights | Trip budget | €450 |
| Food and trains | Trip budget | €170 |

### Still to do
- [x] Book the flights
- [ ] Book the hotel by **Friday**
- [ ] Get a Viva Viagem card

> Keep every receipt for the shared sheet.

---

```
total = 620 + 450 + 170
```''';

KapyMessage _question(String text) =>
    KapyMessage(id: 'q', role: KapyRole.user, text: text, at: _now);

KapyMessage _answer(String text, {KapyEnd? end}) => KapyMessage(
  id: 'a',
  role: KapyRole.assistant,
  text: text,
  at: _now,
  model: KapyModel.cloud,
  matching: 3,
  end: end,
  read: [
    KapyNoteRef(
      noteId: 'n1',
      title: 'Trip budget',
      edited: DateTime(2026, 11, 16),
    ),
    KapyNoteRef(
      noteId: 'n2',
      title: 'Lisbon flights',
      edited: DateTime(2026, 11, 3),
    ),
  ],
);

KapyChat _chat(List<KapyMessage> messages) => KapyChat(
  id: 'c1',
  title: 'Lisbon trip',
  createdAt: _now,
  updatedAt: _now,
  model: KapyModel.cloud,
  messages: messages,
);

FakeKapyAi _ai(List<KapyMessage> messages) => FakeKapyAi(
  pro: true,
  usage: CloudUsage(remaining: 412, limit: 500, resetsAt: DateTime(2026, 12)),
)..set(model: KapyModel.cloud, current: _chat(messages));

Widget _panel(
  FakeKapyAi ai, {
  bool inSheet = false,
  bool Function(String answer)? onAddToNote,
  String? addToNoteTitle,
  ValueChanged<String>? onOpenNote,
}) {
  final controller = KapyAiPanelController()..open(noteId: 'n1');
  addTearDown(controller.dispose);
  return KapyAiPanel(
    kapyAi: ai,
    controller: controller,
    inSheet: inSheet,
    noteOf: (id) => switch (id) {
      'n1' => (title: 'Trip budget', archived: false),
      'n2' => (title: 'Lisbon flights', archived: false),
      _ => null,
    },
    onOpenNote: onOpenNote ?? (_) {},
    onManageAccounts: () {},
    onClose: controller.close,
    onAddToNote: onAddToNote,
    addToNoteTitle: addToNoteTitle,
    now: () => _now,
  );
}

Widget _app(Widget child, {Brightness brightness = Brightness.dark}) =>
    MaterialApp(
      theme: brightness == Brightness.dark
          ? KapyTheme.dark()
          : KapyTheme.light(),
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(child: SizedBox(width: 360, height: 700, child: child)),
      ),
    );

/// Every word on screen, as drawn.
String _shown(WidgetTester tester) => [
  for (final text in tester.widgetList<RichText>(find.byType(RichText)))
    text.text.toPlainText(),
].join('\n');

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  group('blocks', () {
    Future<void> show(WidgetTester tester, String text) => tester.pumpWidget(
      _app(SingleChildScrollView(child: KapyAiMarkdown(text, sources: text))),
    );

    testWidgets('headings are headings, bigger the higher', (tester) async {
      await show(tester, '# One\n## Two\n### Three\n#### Four\nBody');
      double sizeOf(String words) {
        final text = tester
            .widget<RichText>(
              find.byWidgetPredicate(
                (w) => w is RichText && w.text.toPlainText() == words,
              ),
            )
            .text;
        double? found;
        text.visitChildren((span) {
          if (span is TextSpan && span.text == words) {
            found = span.style?.fontSize;
            return false;
          }
          return true;
        });
        return found!;
      }

      expect(sizeOf('One'), greaterThan(sizeOf('Two')));
      expect(sizeOf('Two'), greaterThan(sizeOf('Three')));
      expect(sizeOf('Three'), greaterThan(sizeOf('Body')));
      expect(find.bySemanticsLabel('One'), findsOneWidget);
      expect(_shown(tester), isNot(contains('#')));
    });

    testWidgets('a table is a grid, scrolled sideways when wide', (
      tester,
    ) async {
      final wide = [
        '| ${List.generate(8, (i) => 'Column $i').join(' | ')} |',
        '|${List.filled(8, '---').join('|')}|',
        '| ${List.generate(8, (i) => 'value $i').join(' | ')} |',
      ].join('\n');
      await show(tester, wide);
      expect(find.byType(Table), findsOneWidget);
      expect(find.text('Column 7'), findsOneWidget);
      final scroll = tester.widget<SingleChildScrollView>(
        find.byKey(const ValueKey('kapy-ai-table')),
      );
      expect(scroll.scrollDirection, Axis.horizontal);
      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('kapy-ai-table')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(_shown(tester), isNot(contains('|')));
    });

    group('a wide table or code block, on a desktop', () {
      const table = ValueKey('kapy-ai-table');
      const code = ValueKey('kapy-ai-code');
      final wide = [
        '| ${List.generate(8, (i) => 'Column $i').join(' | ')} |',
        '|${List.filled(8, '---').join('|')}|',
        '| ${List.generate(8, (i) => 'value $i').join(' | ')} |',
        '',
        '```',
        'a very long line of code ' * 8,
        '```',
      ].join('\n');

      Future<ScrollController> showWide(WidgetTester tester) async {
        AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final page = ScrollController();
        addTearDown(page.dispose);
        await tester.pumpWidget(
          _app(
            SingleChildScrollView(
              controller: page,
              child: Column(
                children: [
                  KapyAiMarkdown(wide, sources: wide),
                  const SizedBox(height: 2000),
                ],
              ),
            ),
          ),
        );
        return page;
      }

      ScrollPosition tablePosition(WidgetTester tester, [Key key = table]) =>
          tester
              .state<ScrollableState>(
                find.descendant(
                  of: find.byKey(key),
                  matching: find.byType(Scrollable),
                ),
              )
              .position;

      Future<void> wheel(
        WidgetTester tester,
        Offset delta, [
        Key key = table,
      ]) async {
        final pointer = TestPointer(7, PointerDeviceKind.mouse, 7);
        await tester.sendEventToBinding(
          pointer.hover(tester.getCenter(find.byKey(key))),
        );
        await tester.sendEventToBinding(pointer.scroll(delta));
        await tester.pump();
      }

      testWidgets('the plain wheel scrolls the answer and a mouse drag moves '
          'nothing, as before', (tester) async {
        final page = await showWide(tester);
        await wheel(tester, const Offset(0, 60));
        expect(tablePosition(tester).pixels, 0);
        expect(page.offset, 60);

        final drag = await tester.startGesture(
          tester.getCenter(find.byKey(table)),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(-80, 0));
        await drag.up();
        await tester.pumpAndSettle();
        expect(tablePosition(tester).pixels, 0);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('Shift and the wheel, and a trackpad swipe, scroll it '
          'sideways', (tester) async {
        await showWide(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await wheel(tester, const Offset(0, 50));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        expect(tablePosition(tester).pixels, 50);

        final swipe = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        final at = tester.getCenter(find.byKey(table));
        await swipe.panZoomStart(at);
        for (var i = 1; i <= 4; i++) {
          await swipe.panZoomUpdate(
            at,
            pan: Offset(25.0 * i, 0),
            timeStamp: Duration(milliseconds: 10 * i),
          );
        }
        await swipe.panZoomEnd(timeStamp: const Duration(milliseconds: 50));
        await tester.pumpAndSettle();
        expect(tablePosition(tester).pixels, lessThan(50));
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a thin scrollbar shows while the pointer is over it, and a '
          'mouse drags it', (tester) async {
        await showWide(tester);
        final box = find.byKey(table);
        Scrollbar bar() => tester.widget<Scrollbar>(
          find.ancestor(of: box, matching: find.byType(Scrollbar)).first,
        );
        expect(bar().thumbVisibility, isFalse);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(box));
        await tester.pump();
        expect(bar().thumbVisibility, isTrue);

        final rect = tester.getRect(box);
        final thumb = Offset(rect.left + 20, rect.bottom - 5);
        await tester.pump(const Duration(milliseconds: 300));
        await mouse.moveTo(thumb);
        await tester.pump();
        await mouse.down(thumb);
        await tester.pump(const Duration(milliseconds: 100));
        for (var i = 0; i < 6; i++) {
          await mouse.moveBy(const Offset(10, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await mouse.up();
        await tester.pumpAndSettle();
        expect(tablePosition(tester).pixels, greaterThan(60));

        await mouse.moveTo(Offset(rect.left + 20, rect.top - 40));
        await tester.pump();
        expect(bar().thumbVisibility, isFalse);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a code block\'s wheel goes to the page and Shift moves it '
          'sideways', (tester) async {
        final page = await showWide(tester);
        await wheel(tester, const Offset(0, 60), code);
        expect(tablePosition(tester, code).pixels, 0);
        expect(page.offset, 60);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await wheel(tester, const Offset(0, 50), code);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        expect(tablePosition(tester, code).pixels, 50);
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a code block shows a thin scrollbar on hover that a mouse '
          'drags', (tester) async {
        await showWide(tester);
        Scrollbar bar() => tester.widget<Scrollbar>(
          find
              .ancestor(of: find.byKey(code), matching: find.byType(Scrollbar))
              .first,
        );
        expect(bar().thumbVisibility, isFalse);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(find.byKey(code)));
        await tester.pump();
        expect(bar().thumbVisibility, isTrue);

        final rect = tester.getRect(find.byKey(code));
        final thumb = Offset(rect.left + 20, rect.bottom - 5);
        await tester.pump(const Duration(milliseconds: 300));
        await mouse.moveTo(thumb);
        await tester.pump();
        await mouse.down(thumb);
        await tester.pump(const Duration(milliseconds: 100));
        for (var i = 0; i < 6; i++) {
          await mouse.moveBy(const Offset(10, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await mouse.up();
        await tester.pumpAndSettle();
        expect(tablePosition(tester, code).pixels, greaterThan(60));
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('at the end of a code block the thumb is still there under '
          'the copy button\'s strip, and a mouse drags it back', (
        tester,
      ) async {
        await showWide(tester);
        final position = tablePosition(tester, code);
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        final rect = tester.getRect(find.byKey(code));
        await mouse.moveTo(rect.center);
        await tester.pumpAndSettle();
        final thumb = Offset(rect.right - 20, rect.bottom - 5);
        await mouse.moveTo(thumb);
        await tester.pump();
        await mouse.down(thumb);
        await tester.pump(const Duration(milliseconds: 100));
        for (var i = 0; i < 6; i++) {
          await mouse.moveBy(const Offset(-10, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await mouse.up();
        await tester.pumpAndSettle();
        expect(position.pixels, lessThan(position.maxScrollExtent - 60));
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a code block scrolled sideways keeps its left padding', (
        tester,
      ) async {
        await showWide(tester);
        tablePosition(tester, code).jumpTo(200);
        await tester.pump();
        final rect = tester.getRect(find.byKey(code));
        final panel = tester
            .element(find.byKey(code))
            .palette
            .codePanel
            .toARGB32();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byType(RepaintBoundary).first,
        );
        final origin = boundary.localToGlobal(Offset.zero);
        final image = await tester.runAsync(boundary.toImage);
        final data = await tester.runAsync(image!.toByteData);
        bool inked(int x, int y) {
          final at =
              ((y - origin.dy.round()) * image.width +
                  (x - origin.dx.round())) *
              4;
          return (data!.getUint8(at) << 16 |
                  data.getUint8(at + 1) << 8 |
                  data.getUint8(at + 2)) !=
              panel & 0xFFFFFF;
        }

        final columns = [
          for (var x = rect.left.round() + 2; x < rect.right - 2; x++)
            if ([
              for (var y = rect.top.round() + 9; y < rect.top + 25; y++) y,
            ].any((y) => inked(x, y)))
              x - rect.left.round(),
        ];
        expect(columns, isNotEmpty);
        expect(
          columns.first,
          greaterThanOrEqualTo(10),
          reason: 'no writing in the 10px of padding on the left',
        );
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('the copy button sits on a fade into the block\'s own '
          'surface, over a long line', (tester) async {
        await showWide(tester);
        final surface = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('kapy-ai-code-copy-surface')),
        );
        final panel = tester.element(find.byKey(code)).palette.codePanel;
        final fade = (surface.decoration as BoxDecoration).gradient!.colors;
        expect(fade.first.a, 0);
        expect(fade.last, panel);
        expect(
          tester.getRect(find.byKey(const ValueKey('kapy-ai-code-copy'))).right,
          tester
                  .getRect(
                    find.byKey(const ValueKey('kapy-ai-code-copy-surface')),
                  )
                  .right -
              3,
        );
      }, variant: TargetPlatformVariant.desktop());

      testWidgets('a phone has no scrollbar, and a finger scrolls it', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await tester.pumpWidget(
          _app(
            SingleChildScrollView(child: KapyAiMarkdown(wide, sources: wide)),
          ),
        );
        expect(
          find.descendant(
            of: find.byType(KapyAiMarkdown),
            matching: find.byType(Scrollbar),
          ),
          findsNothing,
        );
        await tester.drag(find.byKey(table), const Offset(-80, 0));
        await tester.pumpAndSettle();
        expect(tablePosition(tester).pixels, greaterThan(40));
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });

    testWidgets('tasks are ticks, quotes and rules are drawn', (tester) async {
      await show(tester, '- [x] Done\n- [ ] Not yet\n\n> Said\n\n---\n\nAfter');
      // A report of the note's tasks, not a control: muted, never a TaskTick.
      expect(find.byKey(const ValueKey('kapy-ai-tick-done')), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-tick-open')), findsOneWidget);
      expect(find.byType(TaskTick), findsNothing);
      expect(find.text('Said'), findsOneWidget);
      expect(_shown(tester), isNot(contains('[')));
      expect(_shown(tester), isNot(contains('>')));
      expect(_shown(tester), isNot(contains('---')));
    });

    testWidgets('code copies itself', (tester) async {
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
      await show(tester, 'Run:\n```sh\nnpm i\nnpm test\n```');
      await tester.tap(find.byKey(const ValueKey('kapy-ai-code-copy')));
      await tester.pump();
      expect(copied, 'npm i\nnpm test');
      await tester.pump(const Duration(seconds: 3));
    });

    group('the copy button on a code block', () {
      final copy = find.byKey(const ValueKey('kapy-ai-code-copy'));

      Rect firstLine(WidgetTester tester, String line) =>
          tester.getRect(find.text(line, findRichText: true).first);

      testWidgets('centres on a one-line block', (tester) async {
        await show(tester, '```\nnpm test\n```');
        expect(
          tester.getCenter(copy).dy,
          closeTo(firstLine(tester, 'npm test').center.dy, 0.1),
        );
      });

      testWidgets('centres on a one-line block on a phone', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await show(tester, '```\nnpm test\n```');
        expect(
          tester.getCenter(copy).dy,
          closeTo(firstLine(tester, 'npm test').center.dy, 0.1),
        );
      });

      testWidgets('keeps its place beside the first line of a longer block', (
        tester,
      ) async {
        await show(tester, '```\nnpm i\nnpm test\nnpm run build\n```');
        expect(
          tester.getCenter(copy).dy,
          closeTo(
            firstLine(tester, 'npm i\nnpm test\nnpm run build').top + 9.5,
            0.1,
          ),
        );
      });
    });

    testWidgets('HTML and pictures stay the characters they were', (
      tester,
    ) async {
      await show(
        tester,
        '<img src="https://x.test/a.png"> ![a](https://x.test/b.png)',
      );
      expect(find.byType(Image), findsNothing);
      expect(_shown(tester), contains('<img'));
    });
  });

  group("the person's own notes and pictures", () {
    final picture = Uint8List.fromList(const [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x48,
      0x44,
      0x52,
      0x00,
      0x00,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x08,
      0x06,
      0x00,
      0x00,
      0x00,
      0x1F,
      0x15,
      0xC4,
      0x89,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x44,
      0x41,
      0x54,
      0x78,
      0x9C,
      0x63,
      0xF8,
      0xCF,
      0xC0,
      0xF0,
      0x1F,
      0x00,
      0x05,
      0x00,
      0x01,
      0xFF,
      0x89,
      0x99,
      0x3D,
      0x1D,
      0x00,
      0x00,
      0x00,
      0x00,
      0x49,
      0x45,
      0x4E,
      0x44,
      0xAE,
      0x42,
      0x60,
      0x82,
    ]);

    Future<List<String>> show(
      WidgetTester tester,
      String text, {
      bool streaming = false,
    }) async {
      final opened = <String>[];
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: KapyAiMarkdown(
              text,
              sources: '',
              streaming: streaming,
              noteTitle: (id) => switch (id) {
                'trip' => 'Lisbon trip 2027',
                _ => null,
              },
              onOpenNote: opened.add,
              picture: (handle) => switch (handle) {
                'media/trip/aa11' => Future.value(picture),
                'media/trip/gone' => Future.value(null),
                _ => null,
              },
            ),
          ),
        ),
      );
      await tester.pump();
      return opened;
    }

    testWidgets("a link to a note shows the note's own title and opens it; "
        'one to a note that is gone is its words', (tester) async {
      final opened = await show(
        tester,
        'See [Read this first!](kapy:note/trip) and '
        '[Old plan](kapy:note/gone).',
      );
      expect(_shown(tester), 'See Lisbon trip 2027 and Old plan.');
      await tester.tapOnText(find.textRange.ofSubstring('Lisbon trip 2027'));
      expect(opened, ['trip']);
      await tester.tapOnText(find.textRange.ofSubstring('Old plan'));
      expect(opened, ['trip']);
    });

    testWidgets('while it is written a link to a note is its words', (
      tester,
    ) async {
      await show(tester, 'See [Lisbon](kapy:note/trip) now', streaming: true);
      expect(_shown(tester), contains('See Lisbon'));
      expect(_shown(tester), isNot(contains('2027')));
    });

    testWidgets('a picture that may be read shows; one that may not, or '
        'whose bytes are not here, is its words', (tester) async {
      await show(
        tester,
        '![the receipt](kapy:media/trip/aa11)\n\n'
        '![the old receipt](kapy:media/trip/gone)\n\n'
        '![hidden one](kapy:media/secret/aa11)\n\n'
        '![a guess](kapy:m3)',
      );
      expect(
        find.byKey(const ValueKey('kapy-ai-picture-media/trip/aa11')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('the receipt'), findsOneWidget);
      final words = _shown(tester);
      expect(words, isNot(contains('the receipt\n')));
      expect(words, contains('the old receipt'));
      expect(words, contains('hidden one'));
      expect(words, contains('a guess'));
      expect(find.byType(Image), findsOneWidget);
    });
  });

  group('sums and the media of notes', () {
    final engine = CalcEngine();
    const sum = 'All in:\n\n:::calc\nFlights: 412\nHotel: 3 × 299\nTotal\n:::';

    Future<void> showSum(WidgetTester tester, {bool streaming = false}) =>
        tester.pumpWidget(
          _app(
            SingleChildScrollView(
              child: KapyAiMarkdown(
                sum,
                sources: '',
                streaming: streaming,
                calc: (calc) => answerCalcResults(calc, engine),
              ),
            ),
          ),
        );

    testWidgets('a sum shows its lines with the results a note would show, '
        "and a total the app works out", (tester) async {
      await showSum(tester);
      expect(find.byKey(const ValueKey('kapy-ai-sum')), findsOneWidget);
      expect(find.byType(ResultChip), findsNWidgets(3));
      expect(find.text('1,309'), findsOneWidget);
      expect(find.text('897'), findsOneWidget);
      expect(_shown(tester), contains('Hotel: 3 × 299'));
    });

    testWidgets('while it is written, or with no calculator, a sum is its '
        'lines', (tester) async {
      await showSum(tester, streaming: true);
      expect(find.byType(ResultChip), findsNothing);
      await tester.pumpWidget(
        _app(
          const SingleChildScrollView(child: KapyAiMarkdown(sum, sources: '')),
        ),
      );
      expect(find.byKey(const ValueKey('kapy-ai-sum')), findsNothing);
      expect(_shown(tester), contains('Flights: 412'));
    });

    final key = Uint8List(32);
    final file = NoteFileRef(
      offset: 0,
      hash: 'f1',
      key: key,
      mime: 'application/pdf',
      bytes: 2048,
      name: 'hotel-booking.pdf',
    );
    final recording = NoteVoiceRef(
      offset: 0,
      hash: 'r1',
      key: key,
      bytes: 1,
      durationMs: 64000,
    );
    const media =
        '![the booking](kapy:media/trip/f1)\n\n'
        '![the voice note](kapy:media/trip/r1)\n\n'
        '![a hidden one](kapy:media/secret/f1)';

    Future<void> showMedia(
      WidgetTester tester, {
      bool scoped = true,
      bool streaming = false,
    }) async {
      final dir = Directory.systemTemp.createTempSync('kapy-answer-media-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final blobs = BlobStore(directory: dir);
      final markdown = KapyAiMarkdown(
        media,
        sources: '',
        streaming: streaming,
        media: (handle) => switch (handle) {
          'media/trip/f1' => AnswerNoteMedia(
            noteId: 'trip',
            noteTitle: 'Lisbon trip',
            ref: file,
          ),
          'media/trip/r1' => AnswerNoteMedia(
            noteId: 'trip',
            noteTitle: 'Lisbon trip',
            ref: recording,
          ),
          _ => null,
        },
      );
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: scoped
                ? KapyAnswerMediaScope(
                    kapyAi: _ai(const []),
                    store: blobs,
                    child: markdown,
                  )
                : markdown,
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets("a note's file and recording show as the note shows them, "
        'with the note they are in; one that may not be read is its words', (
      tester,
    ) async {
      await showMedia(tester);
      expect(find.byKey(const ValueKey('kapy-ai-file-f1')), findsOneWidget);
      expect(find.byType(NoteFileChip), findsOneWidget);
      expect(
        find.byKey(const ValueKey('kapy-ai-recording-r1')),
        findsOneWidget,
      );
      expect(find.byType(NoteVoiceChip), findsOneWidget);
      expect(find.text('In Lisbon trip'), findsNWidgets(2));
      expect(find.bySemanticsLabel(RegExp('^the booking')), findsOneWidget);
      expect(_shown(tester), contains('a hidden one'));
      expect(_shown(tester), isNot(contains('the booking')));
    });

    testWidgets('while it is written, or where the page gives no media, '
        'they are their words', (tester) async {
      await showMedia(tester, streaming: true);
      expect(find.byType(NoteFileChip), findsNothing);
      expect(_shown(tester), contains('the booking'));
      await showMedia(tester, scoped: false);
      expect(find.byType(NoteFileChip), findsNothing);
      expect(find.byType(NoteVoiceChip), findsNothing);
      expect(_shown(tester), contains('the voice note'));
    });
  });

  group('as it is written', () {
    testWidgets('no prefix of a rich answer shows a raw mark', (tester) async {
      final marks = RegExp(r'\*|`|\||#|\[|\]|^[-+>] |^\d\. ', multiLine: true);
      for (var end = 1; end <= _rich.length; end += 3) {
        await tester.pumpWidget(
          _app(
            SingleChildScrollView(
              child: KapyAiMarkdown(
                _rich.substring(0, end),
                sources: '',
                streaming: true,
              ),
            ),
          ),
        );
        final shown = _shown(tester).replaceAll(RegExp('total = .*'), '');
        expect(marks.hasMatch(shown), isFalse, reason: 'at $end: $shown');
      }
    });

    testWidgets('a link opens nothing until the answer is done', (
      tester,
    ) async {
      const text = 'See [the sheet](https://example.com/s) now';
      await tester.pumpWidget(
        _app(KapyAiMarkdown(text, sources: text, streaming: true)),
      );
      expect(_shown(tester), 'See the sheet now');
    });

    testWidgets('the answer flows in, and Stop replaces Ask', (tester) async {
      final ai = _ai([_question('What is the budget?')])
        ..set(answering: true)
        ..writing = (
          chatId: 'c1',
          text: 'You have set aside **€1,240** in all.',
        );
      await tester.pumpWidget(_app(_panel(ai)));
      expect(find.byKey(const ValueKey('kapy-ai-send')), findsNothing);
      // A few frames in, part of it shows; given time, all of it.
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      final early = _shown(tester);
      expect(early, isNot(contains('You have set aside €1,240 in all.')));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_shown(tester), contains('You have set aside €1,240 in all.'));
      expect(find.byKey(const ValueKey('kapy-ai-thinking')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-stop')));
      expect(ai.calls, contains('stopAnswer'));
    });

    testWidgets('before the first word, it says what it is doing', (
      tester,
    ) async {
      final ai = _ai([_question('What is the budget?')])
        ..set(answering: true)
        ..writing = (chatId: 'c1', text: '');
      await tester.pumpWidget(_app(_panel(ai)));
      expect(find.byKey(const ValueKey('kapy-ai-thinking')), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-stop')), findsOneWidget);
    });

    testWidgets('scrolled up to read, the view stays put as it grows', (
      tester,
    ) async {
      final long = List.generate(
        30,
        (i) => 'Line $i of the answer.',
      ).join('\n\n');
      final ai = _ai([_question('Tell me everything'), _answer(long)])
        ..set(answering: true);
      await tester.pumpWidget(_app(_panel(ai)));
      final scrollable = find.descendant(
        of: find.byType(KapyAiConversation),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable.first).position;
      position.jumpTo(200);
      await tester.pump();
      final reading = tester.getTopLeft(find.text('Line 10 of the answer.'));
      ai
        ..set(
          current: _chat([
            _question('Tell me everything'),
            _answer(long),
            _question('More'),
          ]),
        )
        ..writing = (chatId: 'c1', text: 'More words.\n\nAnd more.');
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getTopLeft(find.text('Line 10 of the answer.')), reading);
    });
  });

  group('once written', () {
    testWidgets('Copy copies the Markdown, Add to note hands it over', (
      tester,
    ) async {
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
      String? added;
      final ai = _ai([_question('Budget?'), _answer(_rich)]);
      await tester.pumpWidget(
        _app(_panel(ai, onAddToNote: (md) => (added = md).isNotEmpty)),
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-copy')));
      await tester.pump();
      expect(copied, _rich);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add-to-note')));
      await tester.pump();
      expect(added, _rich);
      expect(find.text('Added to the note'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('no note open, no Add to note', (tester) async {
      await tester.pumpWidget(
        _app(_panel(_ai([_question('Q'), _answer('A')]))),
      );
      expect(find.byKey(const ValueKey('kapy-ai-add-to-note')), findsNothing);
    });

    testWidgets('an answer goes into the open note or a new one', (
      tester,
    ) async {
      String? added;
      String? opened;
      final ai = _ai([_question('Budget?'), _answer(_rich)])..savable.add('a');
      await tester.pumpWidget(
        _app(
          _panel(
            ai,
            onAddToNote: (md) => (added = md).isNotEmpty,
            addToNoteTitle: 'Trip budget',
            onOpenNote: (id) => opened = id,
          ),
        ),
      );
      final add = find.byKey(const ValueKey('kapy-ai-add-to-note'));
      expect(find.byTooltip('Save to a note'), findsOneWidget);

      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.text('Add to “Trip budget”'), findsOneWidget);
      expect(find.text('Save as a new note'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add-add')));
      await tester.pumpAndSettle();
      expect(added, _rich);
      expect(ai.calls, isNot(contains('saveAsNote:a')));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      await tester.tap(add);
      await tester.pumpAndSettle();
      // "Added to the note" still shows over the panel's foot, where this
      // harness has no menu to step aside for; the row's start is clear.
      final saveNew = find.byKey(const ValueKey('kapy-ai-add-new'));
      await tester.tapAt(
        tester.getRect(saveNew).centerLeft + const Offset(12, 0),
      );
      await tester.pumpAndSettle();
      expect(ai.calls, contains('saveAsNote:a'));
      expect(find.text('Saved as a new note'), findsOneWidget);
      await tester.tap(find.text('Open'));
      expect(opened, 'made');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets(
      'an answer that could not land says so, not that it was added',
      (tester) async {
        await tester.pumpWidget(
          _app(
            _panel(
              _ai([_question('Q'), _answer('A')]),
              onAddToNote: (_) => false,
              addToNoteTitle: 'Trip budget',
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('kapy-ai-add-to-note')));
        await tester.pump();
        expect(find.text('Added to the note'), findsNothing);
        expect(
          find.text('Open “Trip budget” to add this to it'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 5));
      },
    );

    testWidgets('with no note open, the answer is saved as a new note', (
      tester,
    ) async {
      final ai = _ai([_question('Q'), _answer('A')])..savable.add('a');
      await tester.pumpWidget(_app(_panel(ai)));
      expect(find.byTooltip('Save as a new note'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add-to-note')));
      await tester.pump();
      expect(ai.calls, contains('saveAsNote:a'));
      expect(find.text('Saved as a new note'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));

      ai.saved = (noteId: null, refused: 'This account is at its note limit.');
      await tester.tap(find.byKey(const ValueKey('kapy-ai-add-to-note')));
      await tester.pump();
      expect(find.text('This account is at its note limit.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a stopped or cut-off answer says so', (tester) async {
      await tester.pumpWidget(
        _app(
          _panel(_ai([_question('Q'), _answer('Half', end: KapyEnd.stopped)])),
        ),
      );
      expect(find.textContaining('Stopped'), findsOneWidget);
      await tester.pumpWidget(
        _app(_panel(_ai([_question('Q'), _answer('Half', end: KapyEnd.cut)]))),
      );
      expect(find.textContaining('Cut off'), findsOneWidget);
    });
  });

  group('goldens', () {
    final frame = GlobalKey();

    Future<void> shoot(
      WidgetTester tester,
      String name,
      FakeKapyAi ai, {
      required Brightness brightness,
      required bool phone,
    }) async {
      final width = phone ? 390.0 : 360.0;
      tester.view.physicalSize = Size(width + 40, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => Container(
                  key: frame,
                  width: width,
                  height: 860,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: context.palette.sidebarBackground,
                    border: Border.all(color: context.palette.separator),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: _panel(ai, inSheet: phone, onAddToNote: (_) => true),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await expectLater(
        find.byKey(frame),
        matchesGoldenFile('goldens/kapy_ai_answer_$name.png'),
      );
    }

    for (final brightness in Brightness.values) {
      for (final phone in [false, true]) {
        final where = '${phone ? 'phone' : 'desktop'}_${brightness.name}';
        testWidgets('a rich answer, $where', (tester) async {
          await shoot(
            tester,
            'rich_$where',
            _ai([_question('What is left to pay for Lisbon?'), _answer(_rich)]),
            brightness: brightness,
            phone: phone,
          );
        });
      }
      testWidgets('an answer being written, ${brightness.name}', (
        tester,
      ) async {
        final ai = _ai([_question('What is left to pay for Lisbon?')])
          ..set(answering: true)
          ..writing = (
            chatId: 'c1',
            text: _rich.substring(0, _rich.indexOf('| Hotel')),
          );
        await shoot(
          tester,
          'writing_${brightness.name}',
          ai,
          brightness: brightness,
          phone: false,
        );
      });
      testWidgets('a long line of code, ${brightness.name}', (tester) async {
        await shoot(
          tester,
          'long_code_${brightness.name}',
          _ai([
            _question('How do I list the files?'),
            _answer(
              'Run this:\n\n```\n${'ls -la ~/Documents/Trips/Lisbon ' * 5}\n```',
            ),
          ]),
          brightness: brightness,
          phone: false,
        );
      });
    }
  });
}
