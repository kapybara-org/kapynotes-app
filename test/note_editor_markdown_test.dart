import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/celebrate.dart';
import 'package:kapy_notes/ui/editor/editor_formatting.dart';
import 'package:kapy_notes/ui/editor/highlighting_controller.dart';
import 'package:kapy_notes/ui/editor/markdown_backdrop.dart';
import 'package:kapy_notes/ui/editor/markdown_syntax.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/note_sliver.dart';
import 'package:kapy_notes/ui/editor/results_gutter.dart';
import 'package:kapy_notes/ui/kapy_cursor_peek.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'test_fonts.dart';

late CalcEngine engine;
late ShortcutPrefs shortcutPrefs;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'note-editor-markdown-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

Widget harness(
  String body, {
  Key? editorKey,
  bool markdown = true,
  bool autofocus = false,
  bool readOnly = false,
  bool light = false,
  double? width,
  double editorTextScale = 1,
  WritingFont writingFont = WritingFont.handwritten,
  List<NoteFormatRange> initialFormats = const [],
  ValueChanged<String>? onBodyChanged,
  ValueChanged<List<NoteFormatRange>>? onFormatsChanged,
  ValueChanged<bool>? onMarkdownEnabledChanged,
  bool phone = false,
  bool calculationsHidden = false,
}) {
  Widget bound(Widget editor) => width == null
      ? editor
      // Width in the tree, not on the view: changing tester.view.physicalSize
      // between pumps does not reach the editor, and this does.
      : Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, height: double.infinity, child: editor),
        );

  return MaterialApp(
    theme: light ? KapyTheme.light() : KapyTheme.dark(),
    home: Scaffold(
      body: bound(
        NoteEditor(
          key: editorKey ?? ValueKey(body),
          noteId: 'markdown',
          phone: phone,
          initialBody: body,
          initialFormats: initialFormats,
          editorTextScale: editorTextScale,
          engine: engine,
          highlighter: Highlighter(engine.registry),
          resultsVisible: true,
          calculationsHidden: calculationsHidden,
          markdownEnabled: markdown,
          readOnly: readOnly,
          onMarkdownEnabledChanged: onMarkdownEnabledChanged,
          autofocus: autofocus,
          onDocumentChanged: (body, formats, attachments, _) {
            onBodyChanged?.call(body);
            onFormatsChanged?.call(formats);
          },
          onSettingsPressed: () {},
          writingFont: writingFont,
          shortcuts: shortcutPrefs,
          // A fixed clock, so the meta row's "Edited" is the same every run.
          now: () => DateTime(2026, 9, 1, 15, 38),
        ),
      ),
    ),
  );
}

/// Decodes the Kapy in the page's corner before a golden: it loads off the
/// fake clock, so without this it shows only once an earlier test has cached
/// it, and the same golden differs alone and in the whole file.
Future<void> settleWithPageKapy(WidgetTester tester) async {
  await tester.runAsync(
    () => precacheImage(
      const AssetImage(KapyCursorPeek.assetPath),
      tester.element(find.byType(NoteEditor)),
    ),
  );
  await tester.pumpAndSettle();
}

TextEditingController controllerOf(WidgetTester tester) =>
    tester.widget<NoteField>(noteField).controller;

/// The middle of the first box [needle] is drawn in, on screen.
Offset centerOf(WidgetTester tester, String needle) {
  final start = controllerOf(tester).text.indexOf(needle);
  return centerOfRange(tester, start, start + needle.length);
}

Offset centerOfRange(WidgetTester tester, int start, int end) {
  final editable = NoteDriver(tester);
  final box = editable
      .boxesFor(TextSelection(baseOffset: start, extentOffset: end))
      .first;
  return editable.toGlobal(
    Offset((box.left + box.right) / 2, (box.top + box.bottom) / 2),
  );
}

/// The style the field draws the first character of [needle] in.
TextStyle styleOf(WidgetTester tester, String needle) {
  final editable = NoteDriver(tester);
  final target = controllerOf(tester).text.indexOf(needle);
  TextStyle? found;
  var offset = 0;
  TextStyle inherited = const TextStyle();
  void visit(InlineSpan span, TextStyle parent) {
    if (found != null) return;
    final style = span.style == null ? parent : parent.merge(span.style);
    if (span is TextSpan) {
      final text = span.text ?? '';
      if (target >= offset && target < offset + text.length) {
        found = style;
        return;
      }
      offset += text.length;
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    } else {
      offset += 1;
    }
  }

  visit(editable.span, inherited);
  return found!;
}

/// The weight the note's writing is set in.
FontWeight? _writingWeight(WidgetTester tester) =>
    tester.widget<NoteField>(noteField).style.fontWeight;

/// Whether the field draws the first character of [needle] at all.
bool isHidden(WidgetTester tester, String needle) {
  final style = styleOf(tester, needle);
  return style.fontSize! < 1 && style.color!.a == 0;
}

/// Types [text] at the caret the way a keyboard does: through the field's
/// input formatters, as one edit.
Future<void> typeAtCaret(WidgetTester tester, String text) async {
  final value = controllerOf(tester).value;
  final caret = value.selection.start;
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: value.text.replaceRange(caret, caret, text),
      selection: TextSelection.collapsed(offset: caret + text.length),
    ),
  );
  await tester.pump();
}

/// Backspace the way a software keyboard sends it: the text without the
/// character before the caret, as one edit.
Future<void> softBackspace(WidgetTester tester) async {
  final value = controllerOf(tester).value;
  final caret = value.selection.start;
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: value.text.replaceRange(caret - 1, caret, ''),
      selection: TextSelection.collapsed(offset: caret - 1),
    ),
  );
  await tester.pump();
}

/// Types [keys] one character at a time, each its own edit.
Future<void> typeKeys(WidgetTester tester, String keys) async {
  for (final key in keys.split('')) {
    await typeAtCaret(tester, key);
  }
}

Future<void> sendShortcut(WidgetTester tester, ShortcutBinding binding) async {
  final modifiers = [
    if (binding.meta) LogicalKeyboardKey.metaLeft,
    if (binding.control) LogicalKeyboardKey.controlLeft,
    if (binding.alt) LogicalKeyboardKey.altLeft,
    if (binding.shift) LogicalKeyboardKey.shiftLeft,
  ];
  for (final key in modifiers) {
    await tester.sendKeyDownEvent(key);
  }
  await tester.sendKeyEvent(binding.logicalKey);
  for (final key in modifiers.reversed) {
    await tester.sendKeyUpEvent(key);
  }
}

Future<void> revealFormatting(WidgetTester tester) async {
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  addTearDown(tester.view.resetViewInsets);
  tester.widget<NoteField>(find.byType(NoteField)).focusNode.requestFocus();
  await tester.pumpAndSettle();
}

Finder chipWithText(String text) => find.widgetWithText(ResultChip, text);

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    engine = CalcEngine();
    shortcutPrefs = ShortcutPrefs(_MemoryStore())..load();
  });

  group('drawing', () {
    testWidgets('a heading is large and bold, its marker hidden', (
      tester,
    ) async {
      await tester.pumpWidget(harness('Note\n# Title\nbody'));
      await tester.pumpAndSettle();

      final title = styleOf(tester, 'Title');
      final body = styleOf(tester, 'body');
      expect(title.fontWeight, FontWeight.w600);
      expect(title.fontSize, greaterThan(body.fontSize!));
      expect(isHidden(tester, '#'), isTrue);
      expect(isHidden(tester, 'Title'), isFalse);
    });

    testWidgets('a bullet and a box keep their room, drawn over', (
      tester,
    ) async {
      await tester.pumpWidget(harness('- item\n- [ ] task'));
      await tester.pumpAndSettle();

      for (final needle in ['-', '[ ]']) {
        final style = styleOf(tester, needle);
        expect(style.color!.a, 0, reason: needle);
        expect(style.fontSize, greaterThan(1), reason: needle);
      }
      expect(styleOf(tester, 'item').color!.a, greaterThan(0));
    });

    testWidgets("a quote's bar stops 4 inside its rows against writing "
        'straight above or below, a result among it, and reaches 2 past them '
        'after a blank line', (tester) async {
      const body = 'Quotes\nx = 2\n> close\n- after\n\n> apart\n\nend';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      final backdrop = find.byType(MarkdownBackdrop);
      final ink = tester.widget<MarkdownBackdrop>(backdrop).colors.quoteBar;
      final box = tester.renderObject<RenderBox>(backdrop);
      final origin = box.localToGlobal(Offset.zero);
      final bars = <Rect>[];
      expect(
        box,
        paints..everything((method, arguments) {
          if (method == #drawRRect &&
              (arguments[1] as Paint).color.toARGB32() == ink.toARGB32()) {
            bars.add((arguments[0] as RRect).outerRect.shift(origin));
          }
          return true;
        }),
      );
      expect(bars, hasLength(2));
      final driver = NoteDriver(tester);
      double caretTop(String word) => driver
          .toGlobal(
            driver.caretRect(TextPosition(offset: body.indexOf(word))).topLeft,
          )
          .dy;
      final [close, apart] = bars..sort((a, b) => a.top.compareTo(b.top));
      expect(apart.height - close.height, closeTo(12, 0.01));
      expect(
        (close.top - caretTop('close')) - (apart.top - caretTop('apart')),
        closeTo(6, 0.01),
      );
    });

    testWidgets('every item\'s words start in one column, nesting a room in', (
      tester,
    ) async {
      // Under a title, so the lines are the writing rather than the title.
      const body =
          'List\n- [ ] task\n- bullet\n  - nested\n    - deeper\n1. number';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      final editable = NoteDriver(tester);
      double x(String word) =>
          editable.caretRect(TextPosition(offset: body.indexOf(word))).left;
      final margin = editable.caretRect(const TextPosition(offset: 0)).left;

      final column = x('task');
      expect(x('bullet'), moreOrLessEquals(column, epsilon: 0.5));
      expect(x('number'), moreOrLessEquals(column, epsilon: 0.5));
      final room = column - margin;
      expect(room, greaterThan(15));
      expect(x('nested') - column, moreOrLessEquals(room, epsilon: 0.5));
      expect(x('deeper') - x('nested'), moreOrLessEquals(room, epsilon: 0.5));
    });

    testWidgets('emphasis, code and a ticked task', (tester) async {
      await tester.pumpWidget(
        harness('**bold** *it* `code`\n- [x] done\n- [ ] open'),
      );
      await tester.pumpAndSettle();

      expect(styleOf(tester, 'bold').fontWeight, FontWeight.w600);
      expect(styleOf(tester, 'it').fontStyle, FontStyle.italic);
      expect(
        styleOf(tester, 'code').fontFamily,
        WritingFont.monospace.fontFamily,
      );
      expect(styleOf(tester, 'done').decoration, TextDecoration.lineThrough);
      expect(
        styleOf(tester, 'open').decoration,
        isNot(TextDecoration.lineThrough),
      );
    });

    testWidgets('off, the same text is drawn as it always was', (tester) async {
      await tester.pumpWidget(
        harness('Note\n# Title\n**bold**', markdown: false),
      );
      await tester.pumpAndSettle();

      expect(styleOf(tester, 'bold').fontWeight, _writingWeight(tester));
      expect(styleOf(tester, 'Title').fontWeight, _writingWeight(tester));
    });

    testWidgets('off, a table is still drawn as a grid', (tester) async {
      await tester.pumpWidget(
        harness(
          'Note\n# Title\n\n| a | b |\n| --- | --- |\n| Tea | 4 |',
          markdown: false,
        ),
      );
      await tester.pumpAndSettle();

      // The setting is per device, so a table written on one has to be readable
      // on another. This is the whole of why a phone showed walls of pipes.
      expect(isHidden(tester, 'Tea'), isTrue);

      // And nothing else markdown does comes along with it.
      expect(styleOf(tester, 'Title').fontWeight, _writingWeight(tester));
      expect(isHidden(tester, '#'), isFalse);
    });

    testWidgets('switching markdown on redraws the open note', (tester) async {
      await tester.pumpWidget(harness('Note\n**bold**', markdown: false));
      await tester.pumpAndSettle();
      expect(styleOf(tester, 'bold').fontWeight, _writingWeight(tester));

      await tester.pumpWidget(harness('Note\n**bold**'));
      await tester.pumpAndSettle();
      expect(styleOf(tester, 'bold').fontWeight, FontWeight.w600);
    });
  });

  group('typing', () {
    testWidgets('"- " stays markdown instead of becoming a bullet glyph', (
      tester,
    ) async {
      await tester.pumpWidget(harness(''));
      await tester.pumpAndSettle();

      await tester.enterNote('-');
      await tester.pumpAndSettle();
      await tester.enterNote('- ');
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '- ');
    });

    testWidgets('Enter continues a markdown list and leaves it when empty', (
      tester,
    ) async {
      await tester.pumpWidget(harness('1. first'));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 8);
      await tester.pump();

      await tester.enterNote('1. first\n');
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '1. first\n2. ');

      await tester.enterNote('1. first\n2. \n');
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '1. first\n');
    });

    testWidgets('"- " on the bullet Return left keeps it one bullet, at the '
        'margin', (tester) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(harness('- milk'));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 6);
      await tester.pump();

      for (final typed in ['- milk\n', '- milk\n- -', '- milk\n- - ']) {
        await tester.enterNote(typed);
        await tester.pumpAndSettle();
      }
      expect(controllerOf(tester).text, '- milk\n- ');

      await tester.enterNote('- milk\n- eggs');
      await tester.pumpAndSettle();
      final items = MarkdownAnalyzer.analyzeWhole(
        controllerOf(tester).text,
      ).listItems;
      expect([for (final item in items) item.depth], [0, 0]);
    }, variant: TargetPlatformVariant.all());

    testWidgets('inside a code block, Enter is only a new line', (
      tester,
    ) async {
      const body = '```\n- not a list\n```';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(
        offset: 16,
      );
      await tester.pump();

      await tester.enterNote('```\n- not a list\n\n```');
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '```\n- not a list\n\n```');
    });

    testWidgets('the app\'s own bullets still continue in a markdown note', (
      tester,
    ) async {
      await tester.pumpWidget(harness('• one'));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 5);
      await tester.pump();

      await tester.enterNote('• one\n');
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '• one\n• ');
    });

    testWidgets('[x] and a space makes a ticked task, from either keyboard', (
      tester,
    ) async {
      await tester.pumpWidget(harness(''));
      await tester.pumpAndSettle();
      await tester.enterNote('[x]');
      await tester.enterNote('[x] ');
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '- [x] ');

      await tester.pumpWidget(
        harness('', editorKey: const ValueKey('keys'), autofocus: true),
      );
      await tester.pumpAndSettle();
      await typeKeys(tester, '[x] done');
      expect(controllerOf(tester).text, '- [x] done');
      expect(
        styleOf(tester, 'done').decoration,
        TextDecoration.lineThrough,
        reason: 'ticked',
      );
    });

    testWidgets('* and + make bullets, and a list keeps its first number', (
      tester,
    ) async {
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();
      // Return twice: the second, on an empty item, leaves the list.
      await typeKeys(tester, '* star\n\n+ plus\n\n3. three\nfour');
      expect(
        controllerOf(tester).text,
        '* star\n+ plus\n3. three\n4. four',
        reason: 'Return continues the list it is in, numbers and all',
      );
      expect(styleOf(tester, '+ plus').color!.a, 0, reason: 'a bullet');
      expect(isHidden(tester, '* star'), isFalse, reason: 'drawn over');
      expect(styleOf(tester, '* star').color!.a, 0, reason: 'a bullet');
    });

    testWidgets('a fence and Return opens a block and closes it', (
      tester,
    ) async {
      await tester.pumpWidget(harness('Intro\n\nOutro', autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 6);
      await tester.pump();

      await typeKeys(tester, '```dart\n- item\n');
      expect(
        controllerOf(tester).text,
        'Intro\n```dart\n- item\n\n```\nOutro',
        reason: 'closed, and no list continued inside it',
      );
      expect(controllerOf(tester).selection.baseOffset, 21);
      expect(
        styleOf(tester, 'Outro').fontFamily,
        styleOf(tester, 'Intro').fontFamily,
      );
    });

    testWidgets('--- under words is a divider, not their underline', (
      tester,
    ) async {
      await tester.pumpWidget(harness('Words', autofocus: true));
      await tester.pumpAndSettle();
      final plain = styleOf(tester, 'Words').fontSize;
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 5);
      await tester.pump();

      await typeKeys(tester, '\n-');
      expect(styleOf(tester, 'Words').fontSize, plain, reason: 'not a heading');
      await typeKeys(tester, '--');
      expect(controllerOf(tester).text, 'Words\n\n---');
      expect(styleOf(tester, 'Words').fontSize, plain);
    });

    testWidgets('markdown is drawn as it is typed', (tester) async {
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();
      await typeKeys(
        tester,
        'a *one* _two_ **three** ~~four~~ `five` [six](https://six.example) '
        'snake_case_name https://seven.example',
      );

      expect(styleOf(tester, 'one').fontStyle, FontStyle.italic);
      expect(styleOf(tester, 'two').fontStyle, FontStyle.italic);
      expect(styleOf(tester, 'three').fontWeight, FontWeight.w600);
      expect(styleOf(tester, 'four').decoration, TextDecoration.lineThrough);
      expect(
        styleOf(tester, 'five').fontFamily,
        isNot(styleOf(tester, 'a ').fontFamily),
      );
      expect(styleOf(tester, 'six').color, isNot(styleOf(tester, 'a ').color));
      for (final marker in [
        '*one',
        '_two',
        '**three',
        '~~four',
        '`five',
        '[six',
      ]) {
        expect(isHidden(tester, marker), isTrue, reason: marker);
      }
      expect(isHidden(tester, '](https://six'), isTrue);
      expect(styleOf(tester, 'case').fontStyle, isNot(FontStyle.italic));
      expect(isHidden(tester, '_case'), isFalse, reason: 'snake_case as typed');
      expect(styleOf(tester, 'seven').color, styleOf(tester, 'six').color);
    });

    testWidgets(
      'Backspace straight after a shortcut gives back what was typed',
      (tester) async {
        await tester.pumpWidget(harness('', autofocus: true));
        await tester.pumpAndSettle();

        // A software keyboard: every key an editing-value update.
        await typeKeys(tester, '# ');
        await softBackspace(tester);
        expect(controllerOf(tester).text, r'\# ');
        await typeKeys(tester, 'not a heading');
        expect(isHidden(tester, r'\#'), isTrue, reason: 'the escape is hidden');
        expect(isHidden(tester, '# not'), isFalse);
        expect(
          styleOf(tester, 'not a heading').fontSize,
          styleOf(tester, '# not').fontSize,
        );

        // A hardware keyboard: Backspace a key event.
        await typeKeys(tester, '\n\n- ');
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(controllerOf(tester).text, '\\# not a heading\n\n\\- ');

        // And only straight after.
        await typeKeys(tester, '\n\n> x');
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(controllerOf(tester).text, '\\# not a heading\n\n\\- \n\n> ');
      },
    );

    testWidgets('Undo straight after a shortcut gives back what was typed', (
      tester,
    ) async {
      await tester.pumpWidget(harness('Words', autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 5);
      // Open a while, so the history holds the note as it was opened.
      await tester.pump(const Duration(seconds: 1));

      await typeKeys(tester, '\n[ ] ');
      expect(controllerOf(tester).text, 'Words\n- [ ] ');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(controllerOf(tester).text, 'Words\n\\[ ] ');

      // The next Undo is an ordinary one.
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(controllerOf(tester).text, 'Words');
    });

    testWidgets('nothing is converted while an input method is composing', (
      tester,
    ) async {
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '[x] ',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 0, end: 4),
        ),
      );
      await tester.pump();
      expect(controllerOf(tester).text, '[x] ');

      final config = tester.testTextInput.setClientArgs!;
      expect(config['autocorrect'], isFalse);
      expect(
        config['smartQuotesType'],
        SmartQuotesType.disabled.index.toString(),
      );
      expect(
        config['smartDashesType'],
        SmartDashesType.disabled.index.toString(),
      );
    });

    testWidgets('Tab nests an item under the one above it', (tester) async {
      await tester.pumpWidget(harness('1. one\n2. two', autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(
        offset: 13,
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '1. one\n   2. two');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '1. one\n2. two');
    });
  });

  group('a plus typed under an amount (KAP-1098)', () {
    const above = 'T\nDesign: €1800\n';
    setUp(() => engine = CalcEngine(ratesPerUsd: const {'EUR': 0.5}));

    Future<void> openAtEnd(
      WidgetTester tester,
      String body, {
      bool calculationsHidden = false,
    }) async {
      final phone = switch (defaultTargetPlatform) {
        TargetPlatform.android || TargetPlatform.iOS => true,
        _ => false,
      };
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        harness(
          body,
          editorKey: UniqueKey(),
          autofocus: true,
          phone: phone,
          calculationsHidden: calculationsHidden,
        ),
      );
      await tester.pumpAndSettle();
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.length,
      );
      await tester.pump();
    }

    testWidgets('stays a plus and adds to it, key by key', (tester) async {
      await openAtEnd(tester, above);

      await typeKeys(tester, '+ 500\n+ 9%');
      await tester.pumpAndSettle();

      expect(controllerOf(tester).text, '$above\\+ 500\n\\+ 9%');
      expect(chipWithText('2,300.00 EUR'), findsOneWidget);
      expect(chipWithText('2,507.00 EUR'), findsOneWidget);
    }, variant: TargetPlatformVariant.all());

    testWidgets(
      'Backspace and Undo take the space back',
      (tester) async {
        await openAtEnd(tester, above);
        // Open a while, so the history holds the note as it was opened.
        await tester.pump(const Duration(seconds: 1));

        await typeKeys(tester, '+ ');
        expect(controllerOf(tester).text, '$above\\+ ');
        await softBackspace(tester);
        expect(controllerOf(tester).text, '$above+');

        await typeKeys(tester, ' ');
        expect(controllerOf(tester).text, '$above\\+ ');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(controllerOf(tester).text, '$above+');
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.linux,
      }),
    );

    testWidgets('makes a bullet everywhere else', (tester) async {
      for (final (body, typed, made) in [
        // Nothing answered above, a blank line between, or the title.
        ('T\nGroceries\n', '+ milk', '+ milk'),
        ('$above\n', '+ 500', '+ 500'),
        ('Budget 500\n', '+ milk', '+ milk'),
        // The other bullets, under an amount too.
        (above, '- 500', '- 500'),
        (above, '* 12', '* 12'),
        // Inside an item that nothing above answers, a plus is still its marker.
        ('T\nGroceries\n- ', '+ milk', 'milk'),
      ]) {
        await openAtEnd(tester, body);

        await typeKeys(tester, typed);
        await tester.pumpAndSettle();

        final text = controllerOf(tester).text;
        expect(text, '$body$made', reason: '$body$typed');
        expect(
          MarkdownAnalyzer.analyzeWhole(text).listItems,
          hasLength(1),
          reason: '$body$typed',
        );
      }
    });

    testWidgets('keeps a plus typed inside an item under an answer', (
      tester,
    ) async {
      await openAtEnd(tester, 'T\n- Coffee: 20\n- ');

      await typeKeys(tester, '+ 50');
      await tester.pumpAndSettle();

      expect(controllerOf(tester).text, 'T\n- Coffee: 20\n- \\+ 50');
      expect(chipWithText('70'), findsOneWidget);
    });

    testWidgets('makes a bullet while the answers are hidden', (tester) async {
      await openAtEnd(tester, above, calculationsHidden: true);

      await typeKeys(tester, '+ 500');

      expect(controllerOf(tester).text, '$above+ 500');
    });
  });

  group('formatting controls', () {
    testWidgets('the bold shortcut writes markers, not a hidden style', (
      tester,
    ) async {
      final bodies = <String>[];
      final formats = <List<NoteFormatRange>>[];
      await tester.pumpWidget(
        harness(
          'a word b',
          autofocus: true,
          onBodyChanged: bodies.add,
          onFormatsChanged: formats.add,
        ),
      );
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection(
        baseOffset: 2,
        extentOffset: 6,
      );
      await tester.pump();

      await sendShortcut(
        tester,
        shortcutPrefs.bindingFor(ShortcutAction.formatBold)!,
      );
      await tester.pumpAndSettle();

      expect(bodies.last, 'a **word** b');
      expect(formats.last, isEmpty);
      // Still selected, so the same key takes it off again.
      await sendShortcut(
        tester,
        shortcutPrefs.bindingFor(ShortcutAction.formatBold)!,
      );
      await tester.pumpAndSettle();
      expect(bodies.last, 'a word b');
    });

    testWidgets('the bar writes headings and lists as markdown', (
      tester,
    ) async {
      // The bar is a phone's.
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(harness('Groceries', autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 9);
      await tester.pumpAndSettle();
      await revealFormatting(tester);

      await tester.tap(find.byKey(const ValueKey('format-style')));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '# Groceries');

      await tester.tap(find.byKey(const ValueKey('format-style')));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '## Groceries');

      await tester.tap(find.byKey(const ValueKey('format-checklist')));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '- [ ] ## Groceries');
    });

    testWidgets('a legacy style is carried across markers put around it', (
      tester,
    ) async {
      final formats = <List<NoteFormatRange>>[];
      await tester.pumpWidget(
        harness(
          'one two three',
          autofocus: true,
          initialFormats: const [
            NoteFormatRange(start: 8, end: 13, format: NoteFormat.italic),
          ],
          onFormatsChanged: formats.add,
        ),
      );
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 3,
      );
      await tester.pump();

      await sendShortcut(
        tester,
        shortcutPrefs.bindingFor(ShortcutAction.formatBold)!,
      );
      await tester.pumpAndSettle();

      expect(controllerOf(tester).text, '**one** two three');
      // The italic on "three" moved with it instead of being dropped.
      expect(formats.last, const [
        NoteFormatRange(start: 12, end: 17, format: NoteFormat.italic),
      ]);
    });
  });

  group('slash commands', () {
    testWidgets('opens only for a slash-led line, never division or a URL', (
      tester,
    ) async {
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();

      await tester.enterNote('/');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('slash-command-menu')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const ValueKey('slash-command-menu')), findsNothing);
      expect(
        controllerOf(tester).text,
        '',
        reason: 'a "/" typed for the menu goes with it',
      );

      await tester.enterNote('/table');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('slash-command-menu')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('slash-command-menu')),
        findsNothing,
        reason: 'Escape leaves a slash line that arrived whole literal',
      );
      expect(controllerOf(tester).text, '/table');

      await tester.enterNote('10 / 2');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('slash-command-menu')), findsNothing);

      await tester.enterNote('https://example.com');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('slash-command-menu')), findsNothing);
    });

    testWidgets('filters commands and inserts the keyboard-picked table size', (
      tester,
    ) async {
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();

      await tester.enterNote('/table');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('slash-command-table')), findsOneWidget);
      expect(find.text('Checklist'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byKey(const ValueKey('table-size-grid')), findsOneWidget);
      expect(find.text('2 columns, 2 rows'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(find.text('3 columns, 3 rows'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        controllerOf(tester).text,
        '|  |  |  |\n'
        '| --- | --- | --- |\n'
        '|  |  |  |\n'
        '|  |  |  |\n'
        '|  |  |  |',
      );
      expect(
        controllerOf(tester).selection,
        const TextSelection.collapsed(offset: 2),
      );
      expect(find.byKey(const ValueKey('slash-command-menu')), findsNothing);
    });

    testWidgets('a table from the slash menu opens on its first cell, whose '
        'grey label typing replaces and the note never keeps', (tester) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();

      await tester.enterNote('/table');
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final cell = find.byKey(const ValueKey('table-cell-editor'));
      expect(cell, findsOneWidget);
      final typing = tester
          .widget<EditableText>(
            find.descendant(of: cell, matching: find.byType(EditableText)),
          )
          .controller
          .value;
      expect(typing.text, isEmpty);
      final field = tester.widget<TextField>(cell);
      expect(field.decoration!.hintText, 'Column 1');
      expect(controllerOf(tester).text, isNot(contains('Column')));

      await tester.enterText(cell, 'Item');
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, startsWith('| Item |  |\n'));

      // The next header starts empty too, with its own label, and what is
      // pasted there is all it holds. A pause first, so that the paste is an
      // undo of its own.
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(cell).controller!.text, isEmpty);
      expect(tester.widget<TextField>(cell).decoration!.hintText, 'Column 2');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => {'text': 'Cost'},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final primary = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(primary);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(primary);
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, startsWith('| Item | Cost |\n'));

      // Undo takes the header back to empty, and its label shows again.
      await tester.sendKeyDownEvent(primary);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(primary);
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, startsWith('| Item |  |\n'));
      expect(tester.widget<TextField>(cell).controller!.text, isEmpty);
      expect(tester.widget<TextField>(cell).decoration!.hintText, 'Column 2');
      expect(controllerOf(tester).text, isNot(contains('Column')));
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('inserts every structural text command from search', (
      tester,
    ) async {
      const cases = <(String, String)>[
        ('todo', '- [ ] '),
        ('bullet', '- '),
        ('number', '1. '),
        ('quote', '> '),
        ('divider', '---\n'),
        ('code', '```\n\n```'),
      ];

      for (final (query, expected) in cases) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(harness('', autofocus: true));
        await tester.pumpAndSettle();

        await tester.enterNote('/$query');
        await tester.pump();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(controllerOf(tester).text, expected, reason: query);
        expect(
          find.byKey(const ValueKey('slash-command-menu')),
          findsNothing,
          reason: query,
        );
      }
    });

    testWidgets('asks before enabling Markdown for a divider', (tester) async {
      bool? enabled;
      await tester.pumpWidget(
        harness(
          '',
          markdown: false,
          autofocus: true,
          onMarkdownEnabledChanged: (value) => enabled = value,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterNote('/divider');
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('Turn on Markdown?'), findsOneWidget);
      expect(controllerOf(tester).text, '/divider');
      await tester.tap(find.byKey(const ValueKey('enable-markdown-command')));
      await tester.pumpAndSettle();

      expect(enabled, isTrue);
      expect(controllerOf(tester).text, '---\n');
    });

    testWidgets('a table asks nothing: it needs no Markdown setting', (
      tester,
    ) async {
      bool? enabled;
      await tester.pumpWidget(
        harness(
          '',
          markdown: false,
          autofocus: true,
          onMarkdownEnabledChanged: (value) => enabled = value,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterNote('/table');
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('Turn on Markdown?'), findsNothing);
      expect(enabled, isNull, reason: 'nothing had to be switched on');
      expect(
        controllerOf(tester).text,
        '|  |  |\n'
        '| --- | --- |\n'
        '|  |  |\n'
        '|  |  |',
      );
    });

    testWidgets('rich-text list commands stay rich without enabling Markdown', (
      tester,
    ) async {
      bool? enabled;
      await tester.pumpWidget(
        harness(
          '',
          markdown: false,
          autofocus: true,
          onMarkdownEnabledChanged: (value) => enabled = value,
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterNote('/todo');
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('Turn on Markdown?'), findsNothing);
      expect(enabled, isNull);
      expect(controllerOf(tester).text, '☐ ');
    });

    testWidgets('turns the line into a heading of the chosen level', (
      tester,
    ) async {
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();

      await tester.enterNote('/heading');
      await tester.pump();
      await tester.pump();
      for (final level in [1, 2, 3]) {
        expect(
          find.byKey(ValueKey('slash-command-heading$level')),
          findsOneWidget,
        );
      }
      await tester.tap(find.byKey(const ValueKey('slash-command-heading2')));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '## ');
    });

    testWidgets('a formula opens as display math around the caret', (
      tester,
    ) async {
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();

      await tester.enterNote('/math');
      await tester.pump();
      await tester.pump();
      expect(find.text('math'), findsOneWidget, reason: 'the alias it found');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '\$\$\n\n\$\$');
      expect(controllerOf(tester).selection.baseOffset, 3);
    });

    testWidgets('table insertion is one undoable editor change', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        debugDefaultTargetPlatformOverride = null;
      });
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();

      await tester.enterNote('/table');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'windows');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'windows');
      await tester.pump();
      expect(controllerOf(tester).text, startsWith('|  |  |\n| --- |'));

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'windows');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;

      expect(controllerOf(tester).text, '/table');
    });

    testWidgets('the table picker fits above a compact software keyboard', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(harness('', autofocus: true));
      await tester.pumpAndSettle();

      await tester.enterNote('/table');
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      final menu = find.byKey(const ValueKey('slash-command-menu'));
      expect(find.byKey(const ValueKey('table-size-grid')), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(menu).bottom, lessThanOrEqualTo(268));
    });
  });

  group('tasks', () {
    testWidgets('a tick strikes its own line, never the plain lines under it', (
      tester,
    ) async {
      final phone = AppPlatform.isMobile;
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        harness(
          'Plan\n- [ ] Send the deck\n  with the numbers\nAgenda first\n'
          'Then the budget\n- [ ] Call Ana',
          phone: phone,
        ),
      );
      await tester.pumpAndSettle();
      bool struck(String needle) =>
          styleOf(tester, needle).decoration == TextDecoration.lineThrough;

      await tester.tapAt(centerOf(tester, '[ ]'));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, contains('- [x] Send the deck'));
      expect(struck('Send the deck'), isTrue);
      expect(struck('with the numbers'), isTrue, reason: 'indented under it');
      expect(struck('Agenda first'), isFalse);
      expect(struck('Then the budget'), isFalse);
      expect(struck('Call Ana'), isFalse, reason: 'a task of its own');

      // Unticked, nothing is struck.
      final box = controllerOf(tester).text.indexOf('[x]');
      await tester.tapAt(centerOfRange(tester, box, box + 3));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, contains('- [ ] Send the deck'));
      for (final line in [
        'Send the deck',
        'with the numbers',
        'Agenda first',
        'Call Ana',
      ]) {
        expect(struck(line), isFalse, reason: line);
      }
    }, variant: TargetPlatformVariant.all());

    testWidgets(
      'a finger ticks a box on a note being read, and the keyboard stays down',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        for (final (body, markdown, box, ticked) in [
          ('- [ ] bread\nAgenda', true, '[ ]', '[x]'),
          (
            '${uncheckedPrefix}bread\nAgenda',
            false,
            uncheckedPrefix.trim(),
            checkedPrefix.trim(),
          ),
        ]) {
          await tester.pumpWidget(
            harness(body, markdown: markdown, phone: true),
          );
          await tester.pumpAndSettle();
          final caret = controllerOf(tester).selection;

          await tester.tapAt(centerOf(tester, box));
          await tester.pumpAndSettle();
          expect(controllerOf(tester).text, isNot(body), reason: body);
          expect(tester.testTextInput.isVisible, isFalse, reason: body);
          expect(controllerOf(tester).selection, caret, reason: body);

          // And back: unticking is the same tap.
          await tester.tapAt(centerOf(tester, ticked));
          await tester.pumpAndSettle();
          expect(controllerOf(tester).text, body, reason: body);
          expect(tester.testTextInput.isVisible, isFalse, reason: body);
        }

        // A tap on the words still opens the keyboard there.
        await tester.tapAt(centerOf(tester, 'Agenda'));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
      },
      variant: TargetPlatformVariant.mobile(),
    );

    testWidgets('a tick while typing keeps the keyboard up', (tester) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        harness('- [ ] bread\nAgenda', phone: true, autofocus: true),
      );
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tapAt(centerOf(tester, '[ ]'));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).text, '- [x] bread\nAgenda');
      expect(tester.testTextInput.isVisible, isTrue);
    }, variant: TargetPlatformVariant.mobile());

    testWidgets('a tap on the box ticks it, and cheers the last one', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness('- [x] milk\n- [ ] bread', autofocus: true),
      );
      await tester.pumpAndSettle();

      final box = controllerOf(tester).text.indexOf('[ ]');
      await tester.tapAt(centerOf(tester, '[ ]'));
      await tester.pump();

      expect(controllerOf(tester).text, '- [x] milk\n- [x] bread');
      expect(controllerOf(tester).text[box + 1], 'x');
      expect(find.byKey(Celebrate.burstKey), findsOneWidget);
      expect(find.byKey(Celebrate.finaleKey), findsOneWidget);
      await tester.pumpAndSettle();

      // Unticking is a correction, and gets no confetti.
      await tester.tapAt(centerOfRange(tester, box, box + 3));
      await tester.pump();
      expect(controllerOf(tester).text, '- [x] milk\n- [ ] bread');
      expect(find.byKey(Celebrate.burstKey), findsNothing);
      await tester.pumpAndSettle();
    });
  });

  group('the calculator', () {
    testWidgets('multiplies with * between operands, however typed', (
      tester,
    ) async {
      for (final (body, result) in [
        ('2*3*4', '24'),
        ('(2+3)*4', '20'),
        ('3 * 4 * 5', '60'),
        ('price = 4\nprice * 3', '12'),
      ]) {
        await tester.pumpWidget(harness('Sums\n$body'));
        await tester.pumpAndSettle();
        expect(chipWithText(result), findsOneWidget, reason: body);
      }
    });

    testWidgets('reads list, quote, code and escaped lines as markdown', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness('- 5 * 1\n\n> 6 * 7\n\n    9 * 8\n\n~~5~~ 11 * 1\n\\- 13 * 1'),
      );
      await tester.pumpAndSettle();

      expect(chipWithText('-5'), findsNothing, reason: 'a bullet, not minus');
      expect(chipWithText('42'), findsNothing, reason: 'a quote');
      expect(chipWithText('72'), findsNothing, reason: 'indented code');
      expect(chipWithText('11'), findsOneWidget, reason: 'struck is not read');
      expect(
        chipWithText('-13'),
        findsOneWidget,
        reason: 'an escaped minus is the minus it shows',
      );
    });

    testWidgets('reads a list item as words, and emphasis as what it holds', (
      tester,
    ) async {
      await tester.pumpWidget(harness('10\n- 5 + 3\n**2 + 2**'));
      await tester.pumpAndSettle();

      expect(chipWithText('-2'), findsNothing);
      expect(chipWithText('4'), findsOneWidget);
    });

    testWidgets('does not read a code block', (tester) async {
      await tester.pumpWidget(harness('```\n9 * 9\n```\n2 * 2'));
      await tester.pumpAndSettle();

      expect(chipWithText('81'), findsNothing);
      expect(chipWithText('4'), findsOneWidget);
    });

    testWidgets('reads as it always did with markdown off', (tester) async {
      await tester.pumpWidget(harness('Sums\n- 5 + 3', markdown: false));
      await tester.pumpAndSettle();
      expect(chipWithText('-2'), findsOneWidget);

      await tester.pumpWidget(harness('Sums\n- 5 + 3'));
      await tester.pumpAndSettle();
      expect(chipWithText('-2'), findsNothing);
    });
  });

  group('links', () {
    testWidgets('a markdown link offers its destination', (tester) async {
      await tester.pumpWidget(
        harness('Read [the docs](https://docs.example/start) today'),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(centerOf(tester, 'the docs'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('link-popover')), findsOneWidget);
      expect(find.text('https://docs.example/start'), findsOneWidget);
    });

    testWidgets('one written in a comment looks like any other (KAP-604)', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(
          'Read [the docs](https://docs.example/start)\n'
          '// or [the guide](https://docs.example/guide)',
        ),
      );
      await tester.pumpAndSettle();

      // The page's links are Paper's sage, underlined.
      expect(
        styleOf(tester, 'the docs').color,
        KapyTheme.darkPalette.accentText,
      );
      expect(styleOf(tester, 'the docs').decoration, TextDecoration.underline);
      expect(
        styleOf(tester, 'the guide').color,
        KapyTheme.darkPalette.accentText,
      );
      expect(styleOf(tester, 'the guide').fontStyle, isNot(FontStyle.italic));

      await tester.tapAt(centerOf(tester, 'the guide'));
      await tester.pumpAndSettle();

      expect(find.text('https://docs.example/guide'), findsOneWidget);
    });

    // Sanjay's lines from KAP-905: an address in angle brackets beside
    // literal HTML and in a bullet with bold words, and a plain one; then
    // addresses against a bracket, written in angle brackets inside one, and
    // left unclosed.
    const pilled =
        'Links\n'
        '<b>Bold HTML</b> and <https://example.com> plain\n'
        '- **Bold bullet** item with <https://example.com> and <b>HTML</b>\n'
        'Plain link https://example.com here\n'
        'See (https://example.com) or (<https://example.com>) too\n'
        'Unclosed <https://example.com';

    /// [text] as the field draws it with every address's `https://` hidden:
    /// the scheme's last slash is a word joiner, so that no row breaks
    /// between the pill's start and its address (KAP-907).
    String drawn(String text) => text.replaceAll('https://', 'https:/\u2060');

    /// The link pills the page paints, on screen.
    List<Rect> paintedPills(WidgetTester tester) {
      final backdrop = find.byType(MarkdownBackdrop);
      final chip = tester.widget<MarkdownBackdrop>(backdrop).colors.chip;
      final box = tester.renderObject<RenderBox>(backdrop);
      final origin = box.localToGlobal(Offset.zero);
      final pills = <Rect>[];
      expect(
        box,
        paints..everything((method, arguments) {
          if (method == #drawRRect &&
              (arguments[1] as Paint).color.toARGB32() == chip.toARGB32()) {
            pills.add((arguments[0] as RRect).outerRect.shift(origin));
          }
          return true;
        }),
      );
      return pills;
    }

    /// The box the character at [offset] is set in, on screen.
    Rect boxAt(WidgetTester tester, int offset) {
      final driver = NoteDriver(tester);
      final box = driver
          .boxesFor(TextSelection(baseOffset: offset, extentOffset: offset + 1))
          .single
          .toRect();
      return box.shift(driver.toGlobal(Offset.zero));
    }

    /// The box the emoji whose two units start at [offset] is set in, on
    /// screen.
    Rect emojiBoxAt(WidgetTester tester, int offset) {
      final driver = NoteDriver(tester);
      return driver
          .boxesFor(TextSelection(baseOffset: offset, extentOffset: offset + 2))
          .single
          .toRect()
          .shift(driver.toGlobal(Offset.zero));
    }

    /// The style the field draws the character at [offset] in.
    TextStyle styleAt(WidgetTester tester, int offset) {
      TextStyle? style;
      var at = 0;
      void visit(InlineSpan span, TextStyle parent) {
        final merged = span.style == null ? parent : parent.merge(span.style);
        if (style != null) return;
        if (span is TextSpan) {
          final length = span.text?.length ?? 0;
          if (offset >= at && offset < at + length) style = merged;
          at += length;
          for (final child in span.children ?? const <InlineSpan>[]) {
            visit(child, merged);
          }
        } else {
          at += 1;
        }
      }

      visit(NoteDriver(tester).span, const TextStyle());
      return style!;
    }

    bool hiddenAt(WidgetTester tester, int offset) {
      final style = styleAt(tester, offset);
      return style.fontSize! < 1 && style.color!.a == 0;
    }

    /// Where the glyph at [offset] ends on screen: its box less any room
    /// the page spaced out after it.
    double inkRight(WidgetTester tester, int offset) {
      final glyph = TextPainter(
        text: TextSpan(
          text: controllerOf(tester).text[offset],
          style: styleAt(tester, offset).copyWith(letterSpacing: 0),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      addTearDown(glyph.dispose);
      return boxAt(tester, offset).left + glyph.width;
    }

    /// The pill painted under the address at [start].
    Rect pillAt(WidgetTester tester, int start) {
      final words = boxAt(tester, start + 'https://example'.length).center;
      return paintedPills(tester).singleWhere((pill) => pill.contains(words));
    }

    /// How far the pill for the address at [start] stands clear of the
    /// glyph before it, at [before], and of the one after it, at [after].
    (double, double) gaps(
      WidgetTester tester,
      int start,
      int before,
      int after,
    ) {
      final pill = pillAt(tester, start);
      return (
        pill.left - inkRight(tester, before),
        boxAt(tester, after).left - pill.right,
      );
    }

    /// The note of [pilled] on a desktop or a phone, in [light] or dark.
    Future<void> pumpPilled(
      WidgetTester tester, {
      required bool phone,
      required bool light,
    }) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = phone
          ? const Size(430, 800)
          : const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        harness(pilled, light: light, writingFont: WritingFont.clean),
      );
      await tester.pumpAndSettle();
    }

    int address(String line) =>
        pilled.indexOf('https://', pilled.indexOf(line));

    /// How far the plain address's pill stands clear of "link" and "here".
    (double, double) plainGaps(WidgetTester tester) {
      final plain = address('Plain link');
      return gaps(tester, plain, plain - 2, pilled.indexOf('here', plain));
    }

    for (final (view, phone) in [('desktop', false), ('phone', true)]) {
      for (final light in [false, true]) {
        final theme = light ? 'light' : 'dark';
        final variant = TargetPlatformVariant.only(
          phone ? TargetPlatform.iOS : TargetPlatform.linux,
        );

        testWidgets(
          'one in angle brackets has the room before its pill that a plain '
          'one has, $view, $theme (KAP-905)',
          (tester) async {
            await pumpPilled(tester, phone: phone, light: light);
            final (plainBefore, _) = plainGaps(tester);
            expect(plainBefore, greaterThan(2), reason: 'the plain one');
            for (final (line, word) in [
              ('<b>Bold HTML', 'and'),
              ('- **Bold bullet', 'with'),
            ]) {
              final start = address(line);
              expect(hiddenAt(tester, start - 1), isTrue);
              final pill = pillAt(tester, start);
              final end = pilled.lastIndexOf(word, start) + word.length - 1;
              expect(
                pill.left - inkRight(tester, end),
                closeTo(plainBefore, 0.5),
                reason: 'the pill after "$word" sits where a plain one would',
              );
            }
            // The words keep the note's text, brackets and all.
            expect(NoteDriver(tester).span.toPlainText(), drawn(pilled));
          },
          variant: variant,
        );

        testWidgets(
          'the space after a pill shows as the one before does, $view, '
          '$theme (KAP-905)',
          (tester) async {
            await pumpPilled(tester, phone: phone, light: light);
            final (plainBefore, plainAfter) = plainGaps(tester);
            expect(
              plainAfter,
              closeTo(plainBefore, 0.5),
              reason: 'before "here"',
            );
            for (final (line, next) in [
              ('<b>Bold HTML', 'plain'),
              ('- **Bold bullet', 'and'),
            ]) {
              final start = address(line);
              final pill = pillAt(tester, start);
              expect(
                boxAt(tester, pilled.indexOf(next, start)).left - pill.right,
                closeTo(plainBefore, 0.5),
                reason: 'the pill before "$next" ends where a plain one would',
              );
            }
            // Each pill keeps its own shape: its reach before the address
            // and its trail after it.
            for (final line in ['Plain link', '<b>Bold HTML', '- **Bold']) {
              final start = address(line);
              final end = start + 'https://example.com'.length;
              final pill = pillAt(tester, start);
              expect(
                boxAt(tester, start + 'https://'.length).left - pill.left,
                closeTo(EditorMetrics.linkChipLead, 0.5),
                reason: 'the reach before the address on "$line"',
              );
              expect(
                pill.right - inkRight(tester, end - 1),
                closeTo(EditorMetrics.linkChipTrail, 0.5),
                reason: 'the trail after the address on "$line"',
              );
            }
          },
          variant: variant,
        );
      }

      testWidgets(
        'a pill keeps clear of the brackets around it, $view '
        '(KAP-905)',
        (tester) async {
          await pumpPilled(tester, phone: phone, light: false);
          final bare = address('See (');
          final angled = pilled.indexOf('https://', bare + 1);
          for (final (start, open, close) in [
            (bare, bare - 1, pilled.indexOf(')', bare)),
            (angled, angled - 2, pilled.indexOf(')', angled)),
          ]) {
            final pill = pillAt(tester, start);
            expect(
              pill.left,
              greaterThanOrEqualTo(inkRight(tester, open) - 0.5),
              reason: 'the pill at $start is clear of its "("',
            );
            expect(
              boxAt(tester, close).left,
              greaterThanOrEqualTo(pill.right - 0.5),
              reason: 'the pill at $start is clear of its ")"',
            );
          }
        },
        variant: TargetPlatformVariant.only(
          phone ? TargetPlatform.iOS : TargetPlatform.linux,
        ),
      );

      testWidgets(
        'a pill keeps clear of a "<" left unclosed, $view '
        '(KAP-905)',
        (tester) async {
          await pumpPilled(tester, phone: phone, light: false);
          final start = address('Unclosed');
          expect(hiddenAt(tester, start - 1), isFalse);
          expect(
            pillAt(tester, start).left,
            greaterThanOrEqualTo(inkRight(tester, start - 1) - 0.5),
          );
        },
        variant: TargetPlatformVariant.only(
          phone ? TargetPlatform.iOS : TargetPlatform.linux,
        ),
      );
    }

    testWidgets('an address in the note\'s name has no pill and no room '
        'for one (KAP-905)', (tester) async {
      const body = 'See https://example.com now\nLinks';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      expect(paintedPills(tester), isEmpty);
      final caret = NoteDriver(tester).caretRect;
      // Only the space's own width between "See" and the address.
      expect(
        caret(const TextPosition(offset: 4)).left -
            caret(const TextPosition(offset: 3)).left,
        lessThan(EditorMetrics.linkChipLead / 2),
      );
    });

    testWidgets('a markdown link stays words, with no pill (KAP-905)', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness('Links\nRead [the docs](https://example.com) today'),
      );
      await tester.pumpAndSettle();
      expect(paintedPills(tester), isEmpty);
    });

    testWidgets('an address beside an emoji keeps the emoji whole '
        '(KAP-905)', (tester) async {
      // An emoji at an address's end is left out of it (KAP-906), so the
      // last character here is another one written as two units.
      const body =
          'Links\n'
          '\u{1F600}https://example.com x\n'
          'See https://example.com/\u{20BB7} y';
      await tester.pumpWidget(harness(body, writingFont: WritingFont.clean));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      bool wellFormed(String text) {
        for (var i = 0; i < text.length; i++) {
          final unit = text.codeUnitAt(i);
          if (unit & 0xFC00 == 0xD800) {
            if (i + 1 == text.length ||
                text.codeUnitAt(i + 1) & 0xFC00 != 0xDC00) {
              return false;
            }
            i++;
          } else if (unit & 0xFC00 == 0xDC00) {
            return false;
          }
        }
        return true;
      }

      final runs = NoteDriver(tester).span.children!.whereType<TextSpan>();
      expect(runs.where((run) => !wellFormed(run.text ?? '')), isEmpty);
      // The room is still there, with the gap an emoji keeps from a pill
      // (KAP-906), spaced out after the hidden `https://` so that it stays
      // with the address (KAP-907).
      final before = body.indexOf('https://') + 'https://'.length - 1;
      expect(
        styleAt(tester, before).letterSpacing,
        EditorMetrics.linkChipLead + EditorMetrics.linkChipEmojiGap,
      );
      final last = body.lastIndexOf('\u{20BB7}');
      expect(styleAt(tester, last).letterSpacing, EditorMetrics.linkChipTrail);
    });

    testWidgets('an address in angle brackets ending in an emoji keeps its '
        'pill, emoji and all (KAP-906)', (tester) async {
      const body = 'Links\nSee <https://a.example/\u{1F389}> here';
      await tester.pumpWidget(harness(body, writingFont: WritingFont.clean));
      await tester.pumpAndSettle();
      final start = body.indexOf('https://');
      final emoji = body.indexOf('\u{1F389}');
      final pill = pillAt(tester, start);
      expect(styleAt(tester, start + 10).fontFamily, AppFonts.ui);
      expect(styleAt(tester, start + 10).fontSize, 15 * 12.5 / 16);
      final driver = NoteDriver(tester);
      final box = driver
          .boxesFor(TextSelection(baseOffset: emoji, extentOffset: emoji + 2))
          .single
          .toRect()
          .shift(driver.toGlobal(Offset.zero));
      expect(box.right, lessThanOrEqualTo(pill.right + 0.5));
    });

    testWidgets('an emoji written straight after an address stays out of '
        'its pill (KAP-906)', (tester) async {
      // Sanjay's line from KAP-906, and an emoji inside an address.
      const body =
          'Links\n'
          'Emoji tight \u{1F389}https://example.com\u{1F389} and '
          '<https://example.com>\u{1F525} done\n'
          'Inside https://example.com/\u{1F389}/x here';
      await tester.pumpWidget(harness(body, writingFont: WritingFont.clean));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      Rect emojiAt(int offset) => emojiBoxAt(tester, offset);

      final plain = body.indexOf('https://');
      final after = body.indexOf('\u{1F389}', plain);
      final pill = pillAt(tester, plain);
      expect(
        emojiAt(after).left,
        greaterThanOrEqualTo(pill.right - 0.5),
        reason: 'the emoji after the plain address is clear of its pill',
      );
      // The box of the emoji before it holds the pill's reach as well.
      final room = styleAt(tester, plain - 2).letterSpacing!;
      expect(
        pill.left,
        greaterThanOrEqualTo(emojiAt(plain - 2).right - room - 0.5),
        reason: 'the emoji before it stays clear too',
      );
      // The pill's trail, and the emoji's gap, sit on the address's own
      // last letter.
      expect(
        styleAt(tester, after - 1).letterSpacing,
        EditorMetrics.linkChipTrail + EditorMetrics.linkChipEmojiGap,
      );
      expect(
        styleAt(tester, after).letterSpacing,
        isNot(EditorMetrics.linkChipTrail),
      );

      final angled = body.indexOf('https://', after);
      final fire = body.indexOf('\u{1F525}');
      expect(
        emojiAt(fire).left,
        greaterThanOrEqualTo(pillAt(tester, angled).right - 0.5),
        reason:
            'the emoji after the angle-bracket address is clear of its '
            'pill',
      );

      final inside = body.indexOf('https://', fire);
      final controller = controllerOf(tester) as HighlightingController;
      final open = controller
          .linksFor(body)
          .singleWhere((link) => link.start == inside);
      expect(open.text, 'https://example.com/\u{1F389}/x');
      expect(
        emojiAt(body.indexOf('\u{1F389}', inside)).right,
        lessThanOrEqualTo(pillAt(tester, inside).right + 0.5),
        reason: 'an emoji inside the address is in its pill',
      );
      // One pill on the line, though the emoji is set in a face of its own.
      final row = boxAt(tester, inside + 'https://example'.length);
      expect(
        paintedPills(tester).where(
          (pill) => row.top < pill.center.dy && pill.center.dy < row.bottom,
        ),
        hasLength(1),
      );
      expect(NoteDriver(tester).span.toPlainText(), drawn(body));
    });

    for (final (view, phone) in [('desktop', false), ('phone', true)]) {
      testWidgets(
        'an emoji against a pill is as clear of it as a bracket, with a gap '
        'of its own, $view (KAP-906)',
        (tester) async {
          AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
          addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          tester.view.physicalSize = phone
              ? const Size(430, 800)
              : const Size(900, 600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          // Sanjay's line from KAP-906, and brackets for comparison.
          const body =
              'Links\n'
              'Emoji tight \u{1F389}https://example.com\u{1F389} and '
              '<https://example.com>\u{1F525} done\n'
              'See (https://example.com) too';
          await tester.pumpWidget(
            harness(body, writingFont: WritingFont.clean),
          );
          await tester.pumpAndSettle();
          const gap = EditorMetrics.linkChipEmojiGap;

          // Where an emoji's glyph ends: its box less the room spaced out
          // after it.
          double emojiEnd(int offset) =>
              emojiBoxAt(tester, offset).right -
              styleAt(tester, offset).letterSpacing!;

          final plain = body.indexOf('https://');
          final pill = pillAt(tester, plain);
          expect(
            pill.left - emojiEnd(plain - 2),
            closeTo(gap, 0.5),
            reason: 'the emoji before the plain address',
          );
          final after = body.indexOf('\u{1F389}', plain);
          expect(
            emojiBoxAt(tester, after).left - pill.right,
            closeTo(gap, 0.5),
            reason: 'the emoji after the plain address',
          );
          final angled = body.indexOf('https://', after);
          final close = body.indexOf('>', angled);
          final fire = body.indexOf('\u{1F525}');
          expect(hiddenAt(tester, close), isTrue);
          expect(
            emojiBoxAt(tester, fire).left - pillAt(tester, angled).right,
            closeTo(gap + boxAt(tester, close).width, 0.5),
            reason: 'the emoji after the angle-bracket address',
          );

          // A bracket keeps only the room its own glyph has.
          final bare = body.indexOf('https://', fire);
          final bracketed = pillAt(tester, bare);
          expect(bracketed.left - inkRight(tester, bare - 1), closeTo(0, 0.5));
          expect(
            boxAt(tester, body.indexOf(')', bare)).left - bracketed.right,
            closeTo(0, 0.5),
          );

          // Each pill keeps its own shape: its reach before the address and
          // its trail after it.
          for (final (start, end) in [
            (plain, after),
            (angled, close),
            (bare, body.indexOf(')', bare)),
          ]) {
            final each = pillAt(tester, start);
            expect(
              boxAt(tester, start + 'https://'.length).left - each.left,
              closeTo(EditorMetrics.linkChipLead, 0.5),
            );
            expect(
              each.right - inkRight(tester, end - 1),
              closeTo(EditorMetrics.linkChipTrail, 0.5),
            );
          }
        },
        variant: TargetPlatformVariant.only(
          phone ? TargetPlatform.iOS : TargetPlatform.linux,
        ),
      );
    }

    testWidgets('inline code beside an emoji keeps the emoji whole '
        '(KAP-905)', (tester) async {
      const body =
          'Code\n'
          'Run \u{1F600}`make` now\n'
          'Then `ship\u{1F600}` later';
      await tester.pumpWidget(harness(body, writingFont: WritingFont.clean));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final reach = EditorMetrics.codeChipReach;
      expect(styleAt(tester, body.indexOf('\u{1F600}')).letterSpacing, reach);
      expect(
        styleAt(tester, body.lastIndexOf('\u{1F600}')).letterSpacing,
        reach,
      );
    });

    testWidgets('one in angle brackets being edited sets its pill after its '
        'shown bracket (KAP-905)', (tester) async {
      await tester.pumpWidget(
        harness(pilled, autofocus: true, writingFont: WritingFont.clean),
      );
      await tester.pumpAndSettle();
      final bracket = pilled.indexOf('<https://');
      final at = bracket + 1;
      final andEnd = inkRight(tester, pilled.indexOf(' and ') + 3);

      // Each caret place from the space before the bracket into the address
      // moves on from the last and stays clear of "and", with the bracket
      // hidden (the caret on another line) and shown (the caret beside it).
      final driver = NoteDriver(tester);
      for (final caret in [pilled.length, at]) {
        driver.controller.selection = TextSelection.collapsed(offset: caret);
        await tester.pump();
        var lastX = andEnd;
        for (var offset = bracket; offset <= at + 3; offset++) {
          final x = driver
              .toGlobal(driver.caretRect(TextPosition(offset: offset)).topLeft)
              .dx;
          expect(
            x,
            greaterThanOrEqualTo(lastX),
            reason: 'the caret at $offset, with the caret at $caret',
          );
          lastX = x;
        }
      }

      // Beside the bracket, it shows, and the pill starts after it.
      driver.controller.selection = TextSelection.collapsed(offset: at);
      await tester.pump();
      expect(hiddenAt(tester, bracket), isFalse);
      expect(boxAt(tester, bracket).left, greaterThan(andEnd));
      expect(
        pillAt(tester, at).left,
        greaterThanOrEqualTo(inkRight(tester, bracket) - 0.5),
        reason: 'the shown "<" stays out of the pill',
      );
      // And the shown ">" after it.
      final close = pilled.indexOf('>', at);
      expect(hiddenAt(tester, close), isFalse);
      expect(
        boxAt(tester, close).left,
        greaterThanOrEqualTo(pillAt(tester, at).right - 0.5),
        reason: 'the shown ">" stays out of the pill',
      );
    });

    /// How many link icons the page paints, on screen.
    int paintedIcons(WidgetTester tester) {
      final backdrop = find.byType(MarkdownBackdrop);
      final ink = tester.widget<MarkdownBackdrop>(backdrop).colors.chipInk;
      var paths = 0;
      expect(
        tester.renderObject<RenderBox>(backdrop),
        paints..everything((method, arguments) {
          if (method == #drawPath &&
              (arguments[1] as Paint).color.toARGB32() == ink.toARGB32()) {
            paths++;
          }
          return true;
        }),
      );
      return paths ~/ KapyIcons.linkRounded.paths.length;
    }

    for (final width in [300.0, 340.0, 380.0]) {
      testWidgets('a pill that wraps starts on its address\'s row and stays '
          'inside the margins, ${width.toInt()} wide (KAP-907)', (
        tester,
      ) async {
        // Sanjay's line from KAP-906, and addresses that wrap at a phone's
        // width: whole, from the start of a line, inside themselves, in a
        // bullet, and bare.
        const body =
            'Links\n'
            'Emoji tight \u{1F389}https://example.com\u{1F389} and '
            '<https://example.com>\u{1F525} done\n'
            'Plain link near the row end https://example.com here\n'
            'Words in brackets go <https://example.com/docs> after\n'
            'https://example.com at the start of a line\n'
            'Long https://example.com/a/very/long/path/that/wraps/twice end\n'
            '- a bullet whose link <https://example.com> wraps\n'
            'A bare one near the row end example.com here';
        await tester.pumpWidget(
          harness(body, width: width, writingFont: WritingFont.clean),
        );
        await tester.pumpAndSettle();
        final driver = NoteDriver(tester);
        final left = driver.toGlobal(Offset.zero).dx;
        final right = left + driver.columnWidth;
        final pills = paintedPills(tester);

        // Where each address is shown from: past its hidden `https://`, or
        // from its first letter when it is written bare.
        final schemed = [
          for (final match in 'https://'.allMatches(body)) match.end,
        ];
        final bare = body.indexOf('example.com', body.indexOf('A bare'));
        expect(schemed, hasLength(7));

        // The boxes of the address shown from [start], on screen.
        List<Rect> shown(int start) => [
          for (
            var at = start;
            at < body.length && !' >\u{D83C}'.contains(body[at]);
            at++
          )
            boxAt(tester, at),
        ];
        final addresses = [...schemed, bare].expand(shown).toList();

        for (final pill in pills) {
          expect(pill.left, greaterThanOrEqualTo(left - 0.5));
          expect(pill.right, lessThanOrEqualTo(right + 0.5));
          expect(
            addresses.where((box) => pill.contains(box.center)),
            isNotEmpty,
            reason: 'the pill at $pill holds some of its address',
          );
        }
        // Each address written out with its `https://` starts its pill, and
        // its one icon, in the room before it, on the row it starts.
        for (final start in schemed) {
          final first = boxAt(tester, start);
          expect(
            pills.where(
              (pill) =>
                  pill.contains(first.center) &&
                  (pill.left - (first.left - EditorMetrics.linkChipLead))
                          .abs() <
                      0.5,
            ),
            hasLength(1),
            reason: 'the pill of the address at $start',
          );
        }
        expect(paintedIcons(tester), inInclusiveRange(7, 8));
      });
    }

    testWidgets('a bare address that starts a row or a line is set in for '
        'its pill, and the caret and a selection follow it (KAP-907)', (
      tester,
    ) async {
      const body =
          'Links\n'
          'example.com on a line of its own\n'
          'A bare one near the row end example.com here';
      await tester.pumpWidget(
        harness(body, width: 300, writingFont: WritingFont.clean),
      );
      await tester.pumpAndSettle();
      final driver = NoteDriver(tester);
      final left = driver.toGlobal(Offset.zero).dx;
      final atStart = body.indexOf('example.com');
      final wrapped = body.indexOf('example.com', atStart + 1);
      // It does start the second row of its line at this width.
      expect(
        boxAt(tester, wrapped).top,
        greaterThan(boxAt(tester, body.indexOf('A bare')).bottom - 1),
      );
      for (final start in [atStart, wrapped]) {
        final first = boxAt(tester, start);
        expect(
          first.left - left,
          closeTo(EditorMetrics.linkChipLead, 0.5),
          reason: 'the address at $start is set in by the lead',
        );
        final pill = pillAt(tester, start - 'https://'.length);
        expect(pill.left, closeTo(left, 0.5));
        expect(pill.right, lessThanOrEqualTo(left + driver.columnWidth));

        // The caret before its first letter stands where that letter does,
        // and a place on the row finds the letter drawn there.
        final caret = driver.caretRect(TextPosition(offset: start));
        expect(driver.toGlobal(caret.topLeft).dx, closeTo(first.left, 0.5));
        expect(
          driver.state.positionAt(boxAt(tester, start + 1).centerRight).offset,
          start + 2,
        );
        // A selection over it is drawn over its words.
        final selected = driver.boxesFor(
          TextSelection(baseOffset: start, extentOffset: start + 7),
        );
        expect(
          selected.single.toRect().shift(driver.toGlobal(Offset.zero)).left,
          closeTo(first.left, 0.5),
        );
      }
      expect(paintedIcons(tester), 2);
    });

    testWidgets('a pill first in a list item, a quote or a task leaves its '
        'marker clear, written out or bare (KAP-907)', (tester) async {
      const body =
          'Links\n'
          '- https://example.com in a bullet\n'
          '1. https://example.com in a list\n'
          '> https://example.com in a quote\n'
          '- [ ] https://example.com in a task\n'
          '- example.com in a bullet\n'
          '1. example.com in a list\n'
          '> example.com in a quote\n'
          '- [ ] example.com in a task';
      await tester.pumpWidget(harness(body, writingFont: WritingFont.clean));
      await tester.pumpAndSettle();
      final written = [
        for (final match in 'https://'.allMatches(body)) match.start,
      ];
      final bare = [
        for (final match in 'example.com'.allMatches(body))
          if (body[match.start - 1] == ' ') match.start,
      ];
      expect(written, hasLength(4));
      expect(bare, hasLength(4));
      for (var i = 0; i < 4; i++) {
        final start = written[i];
        final pill = pillAt(tester, start);
        expect(
          pill.left,
          greaterThanOrEqualTo(boxAt(tester, start - 1).right - 0.5),
          reason: 'the pill at $start starts past its marker\'s room',
        );
        expect(
          boxAt(tester, start + 'https://'.length).left - pill.left,
          closeTo(EditorMetrics.linkChipLead, 0.5),
          reason: 'the pill at $start keeps its own room',
        );
        // A bare address in the same place has the same pill.
        final plain = pillAt(tester, bare[i] - 'https://'.length);
        expect(plain.left, closeTo(pill.left, 0.5), reason: 'at ${bare[i]}');
        expect(
          boxAt(tester, bare[i]).left - plain.left,
          closeTo(EditorMetrics.linkChipLead, 0.5),
        );
      }
    });

    for (final width in [300.0, 360.0]) {
      testWidgets('an address that wraps inside itself keeps the pill\'s end '
          'room at each cut, inside the margins, ${width.toInt()} wide '
          '(KAP-911)', (tester) async {
        // Sanjay's long addresses at a narrow width: written out, bare at
        // the start of a line, after words, and first in a bullet and in a
        // numbered item, whose carried-on rows are cut at the hang.
        const body =
            'Links\n'
            'Long https://example.com/a/very/long/path/that/wraps/twice end\n'
            'example.com/a/very/long/bare/path/that/wraps/on/its/own\n'
            'Words then example.com/another/long/bare/path/to/wrap here\n'
            '- a bullet https://example.com/with/a/long/path/that/wraps\n'
            '1. https://example.com/numbered/with/a/long/path/that/wraps';
        await tester.pumpWidget(
          harness(
            body,
            width: width,
            autofocus: true,
            writingFont: WritingFont.clean,
          ),
        );
        await tester.pumpAndSettle();
        final driver = NoteDriver(tester);
        final left = driver.toGlobal(Offset.zero).dx;
        final right = left + driver.columnWidth;
        const gap = EditorMetrics.linkChipTrail;

        // Where each address is shown from: past its hidden `https://`, or
        // from its first letter where it is written bare.
        final starts = [
          for (final match in 'https://'.allMatches(body)) match.end,
          body.indexOf('example.com/a/very/long/bare'),
          body.indexOf('example.com/another'),
        ];
        int endOf(int start) {
          var at = start;
          while (at < body.length && !' \n'.contains(body[at])) {
            at++;
          }
          return at;
        }

        /// The address at [start]'s characters, row by row, as their
        /// offsets and boxes on screen.
        List<List<(int, Rect)>> rowsOf(int start) {
          final rows = <List<(int, Rect)>>[];
          for (var at = start; at < endOf(start); at++) {
            final box = boxAt(tester, at);
            if (rows.isNotEmpty &&
                (rows.last.last.$2.center.dy - box.center.dy).abs() < 1) {
              rows.last.add((at, box));
            } else {
              rows.add([(at, box)]);
            }
          }
          return rows;
        }

        final pills = paintedPills(tester);
        for (final pill in pills) {
          expect(pill.left, greaterThanOrEqualTo(left - 0.5));
          expect(pill.right, lessThanOrEqualTo(right + 0.5));
        }
        var cuts = 0;
        for (final start in starts) {
          final rows = rowsOf(start);
          expect(
            rows.length,
            greaterThan(1),
            reason: 'the address at $start wraps at this width',
          );
          for (final (index, row) in rows.indexed) {
            final first = row.first.$2;
            final last = row.last.$2;
            final pill = pills.singleWhere(
              (pill) => pill.contains(first.center),
              orElse: () => fail('no pill under the row at ${row.first.$1}'),
            );
            expect(pill.contains(last.center), isTrue);
            if (index > 0) {
              cuts++;
              expect(
                first.left - pill.left,
                closeTo(gap, 0.5),
                reason: 'the cut before ${row.first.$1} keeps the room',
              );
              // The caret before the row's first letter stands at the
              // letter, not at the cut.
              final caret = driver.caretRect(
                TextPosition(offset: row.first.$1),
              );
              expect(
                driver.toGlobal(caret.topLeft).dx,
                closeTo(first.left, 0.5),
              );
            }
            if (index < rows.length - 1) {
              expect(
                pill.right - last.right,
                closeTo(gap, 0.5),
                reason: 'the cut after ${row.last.$1} keeps the room',
              );
            }
          }
        }
        expect(cuts, greaterThanOrEqualTo(starts.length));

        // A bullet's and a numbered item's carried-on rows are cut where
        // their words hang, past the marker.
        for (final marker in ['- a bullet', '1. https']) {
          final words = body.indexOf(marker) + marker.indexOf(' ') + 1;
          final start = starts.firstWhere((start) => start > words);
          final hang = boxAt(tester, words).left;
          for (final row in rowsOf(start).skip(1)) {
            final pill = pills.singleWhere(
              (pill) => pill.contains(row.first.$2.center),
            );
            expect(pill.left, closeTo(hang, 0.5));
          }
        }

        // A selection over the cut covers its room, as it covers the trail.
        // Selected, the address shows its scheme and may wrap anew, so its
        // rows are read after.
        final long = starts.first;
        driver.controller.selection = TextSelection(
          baseOffset: long,
          extentOffset: endOf(long),
        );
        await tester.pump();
        final rows = rowsOf(long);
        final tint = driver.selectionColor!;
        final selected = <Rect>[];
        for (final line
            in tester.allRenderObjects.whereType<RenderNoteLine>()) {
          final origin = line.localToGlobal(Offset.zero);
          expect(
            line,
            paints..everything((method, arguments) {
              if (method == #drawRect &&
                  (arguments[1] as Paint).color.toARGB32() == tint.toARGB32()) {
                selected.add((arguments[0] as Rect).shift(origin));
              }
              return true;
            }),
          );
        }
        for (final (index, row) in rows.indexed) {
          final pill = paintedPills(
            tester,
          ).singleWhere((pill) => pill.contains(row.first.$2.center));
          final over = selected.where(
            (rect) => (rect.center.dy - row.first.$2.center.dy).abs() < 1,
          );
          expect(over, isNotEmpty);
          if (index > 0) {
            expect(
              over.map((rect) => rect.left).reduce(math.min),
              closeTo(pill.left, 0.5),
            );
          }
          if (index < rows.length - 1) {
            expect(
              over.map((rect) => rect.right).reduce(math.max),
              closeTo(pill.right, 0.5),
            );
          }
        }
      });
    }

    testWidgets('a bullet or a box before a bare address stays where it is '
        'before words (KAP-907)', (tester) async {
      const body =
          'Links\n'
          '- words in a bullet\n'
          '- example.com in a bullet\n'
          '- https://example.com in a bullet\n'
          '\u2610 words by a box\n'
          '\u2610 example.com by a box';
      await tester.pumpWidget(harness(body, writingFont: WritingFont.clean));
      await tester.pumpAndSettle();
      final backdrop = find.byType(MarkdownBackdrop);
      final chip = tester.widget<MarkdownBackdrop>(backdrop).colors.chip;
      final bullets = <double>[];
      final boxes = <double>[];
      expect(
        tester.renderObject<RenderBox>(backdrop),
        paints..everything((method, arguments) {
          if (method == #drawCircle) {
            bullets.add((arguments[0] as Offset).dx);
          } else if (method == #drawRRect &&
              (arguments[1] as Paint).color.toARGB32() != chip.toARGB32()) {
            final box = (arguments[0] as RRect).outerRect;
            if ((box.width - box.height).abs() < 0.5) boxes.add(box.left);
          }
          return true;
        }),
      );
      expect(bullets, hasLength(3));
      expect(bullets[1], closeTo(bullets[0], 0.5), reason: 'bare');
      expect(bullets[2], closeTo(bullets[0], 0.5), reason: 'written out');
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box, closeTo(boxes.first, 0.5), reason: 'boxes at $boxes');
      }
    });
  });

  group('live preview', () {
    testWidgets('markers show beside a caret moved to them, not typed to', (
      tester,
    ) async {
      const body = 'Say **bold** now';
      await tester.pumpWidget(harness(body, autofocus: true));
      await tester.pumpAndSettle();
      expect(isHidden(tester, '**'), isTrue);

      // Moved there: shown, so the writer can see which side they are on.
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.indexOf('** now'),
      );
      await tester.pump();
      expect(isHidden(tester, '**'), isFalse);
      expect(styleOf(tester, '**').color, KapyTheme.darkPalette.textTertiary);

      // Typed there: hidden again, the way a word processor shows bold.
      await typeAtCaret(tester, 'er');
      expect(controllerOf(tester).text, 'Say **bolder** now');
      expect(isHidden(tester, '**'), isTrue);

      // Away from them: hidden.
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 1);
      await tester.pump();
      expect(isHidden(tester, '**'), isTrue);
    });

    testWidgets('nothing is shown as written in a note not being edited', (
      tester,
    ) async {
      await tester.pumpWidget(harness('```\ncode\n```'));
      await tester.pumpAndSettle();
      expect(isHidden(tester, '```'), isTrue);
    });

    testWidgets('a code block\'s fences show with the caret in it', (
      tester,
    ) async {
      const body = '```\ncode\n```\nafter';
      await tester.pumpWidget(harness(body, autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.length,
      );
      await tester.pump();
      expect(isHidden(tester, '```'), isTrue);

      controllerOf(tester).selection = const TextSelection.collapsed(offset: 6);
      await tester.pump();
      expect(isHidden(tester, '```'), isFalse);
    });

    testWidgets('a table stays a grid with the caret in it', (tester) async {
      const body = '| a | b |\n|---|---|\n| Tea | 4 |\n\nafter';
      await tester.pumpWidget(harness(body, autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.length,
      );
      await tester.pump();
      expect(styleOf(tester, 'Tea').color!.a, 0);
      expect(styleOf(tester, 'Tea').fontSize, lessThan(1));

      // This is the bug: the caret landing in a table turned the grid back into
      // `| Tea | 4 |` under the hand that touched it. Now nothing changes.
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.indexOf('Tea') + 1,
      );
      await tester.pump();
      expect(styleOf(tester, 'Tea').color!.a, 0);
      expect(styleOf(tester, 'Tea').fontSize, lessThan(1));
    });

    testWidgets('tapping a cell opens a field over it, and typing splices it', (
      tester,
    ) async {
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |';
      String? latest;
      await tester.pumpWidget(
        harness(body, onBodyChanged: (value) => latest = value),
      );
      await tester.pumpAndSettle();

      // Worked out before the editor opens: once it is, there are two
      // TextFields in the tree and the helpers above cannot tell them apart.
      // The row's spacer is the one box of a hidden row with real height, and it
      // sits at the grid's left edge — so its centre is in the first column.
      final rowStart = body.indexOf('| Tea');
      final firstCell = centerOfRange(tester, rowStart, rowStart + 1);

      await tester.tapAt(firstCell);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('table-cell-editor')), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('table-cell-editor')),
        'Coffee',
      );
      await tester.pumpAndSettle();
      expect(latest, '| a | b |\n| --- | --- |\n| Coffee | 4 |');

      // A press anywhere else finishes editing.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('table-cell-editor')), findsNothing);
    });

    testWidgets('pasted pipes and line breaks stay inside one cell', (
      tester,
    ) async {
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |';
      String? latest;
      await tester.pumpWidget(
        harness(body, onBodyChanged: (value) => latest = value),
      );
      await tester.pumpAndSettle();
      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();

      final field = find.byKey(const ValueKey('table-cell-editor'));
      await tester.enterText(field, 'a | b\nc');
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(field).controller!.text, 'a \\| b\nc');
      expect(latest, '| a | b |\n| --- | --- |\n| a \\| b<br>c | 4 |');
    });

    testWidgets('Tab walks the cells, and past the last one adds a row', (
      tester,
    ) async {
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |';
      String? latest;
      await tester.pumpWidget(
        harness(body, onBodyChanged: (value) => latest = value),
      );
      await tester.pumpAndSettle();
      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();

      // Scoped by key, so the note's own field is never mistaken for this one.
      final cell = find.byKey(const ValueKey('table-cell-editor'));
      String editing() => tester.widget<TextField>(cell).controller!.text;
      expect(editing(), 'Tea');

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(editing(), '4');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(editing(), 'Tea', reason: 'Shift+Tab goes back');

      // Tab off the end of the last row makes a new one and moves into it.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(latest, '| a | b |\n| --- | --- |\n| Tea | 4 |\n|  |  |');
      expect(editing(), isEmpty, reason: 'the new row\'s first cell');
    });

    testWidgets('what is typed straight after Tab adds a row goes into the '
        'new cell alone', (tester) async {
      // The Linux pass on 1.35.21: Tab off a header with two lines, then
      // "Item" before the next frame, wrote "line one<br>line twoItem": the
      // field still held the cell it had left, and its words went with the
      // typing into the new row.
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      const body = 'Table\n\n| line one<br>line two |\n| --- |';
      String? latest;
      await tester.pumpWidget(
        harness(body, onBodyChanged: (value) => latest = value),
      );
      await tester.pumpAndSettle();
      final header = body.indexOf('| line');
      await tester.tapAt(centerOfRange(tester, header, header + 1));
      await tester.pumpAndSettle();
      final cell = find.byKey(const ValueKey('table-cell-editor'));
      TextEditingController field() =>
          tester.widget<TextField>(cell).controller!;
      expect(field().text, 'line one\nline two');

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      // The keys that follow, as the text input sends them: onto whatever the
      // field holds now, before a frame has placed it over the new cell.
      final typed = '${field().text}Item';
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: typed,
          selection: TextSelection.collapsed(offset: typed.length),
        ),
      );
      await tester.pumpAndSettle();

      expect(latest, '$body\n| Item |');
      expect(field().text, 'Item');
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('Return starts a new line in the cell, kept as <br>', (
      tester,
    ) async {
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |';
      String? latest;
      await tester.pumpWidget(
        harness(body, onBodyChanged: (value) => latest = value),
      );
      await tester.pumpAndSettle();
      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
      await tester.enterText(
        find.byKey(const ValueKey('table-cell-editor')),
        'Tea\nand cake',
      );
      await tester.pumpAndSettle();

      expect(latest, '| a | b |\n| --- | --- |\n| Tea<br>and cake | 4 |');
    });

    testWidgets('every keystroke stays in the cell, not only the first', (
      tester,
    ) async {
      // The reported bug: each splice went back into the note with a toolbar
      // cause, and for that cause the note's field asks for the keyboard. It
      // took focus from the cell, so the next key landed among the table's
      // hidden pipes. `enterText` by finder cannot see that — it writes to
      // whichever field it is pointed at — so this types into whatever field
      // holds the keyboard, as a person does.
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |\n| Cake | 5 |';
      String? latest;
      await tester.pumpWidget(
        harness(body, onBodyChanged: (value) => latest = value),
      );
      await tester.pumpAndSettle();
      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();
      // Down a row, so the note's parked caret has somewhere new to go.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      for (final typed in ['Teas', 'Teas a', 'Teas an', 'Teas and']) {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: typed,
            selection: TextSelection.collapsed(offset: typed.length),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'table cell',
          reason: 'after "$typed"',
        );
      }
      expect(latest, '| a | b |\n| --- | --- |\n| Tea | 4 |\n| Teas and | 5 |');
    });

    testWidgets('arrow keys walk the grid and leave it at its edges', (
      tester,
    ) async {
      const body = 'before\n\n| a | b |\n| --- | --- |\n| Tea | 4 |\n\nafter';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();

      final cell = find.byKey(const ValueKey('table-cell-editor'));
      TextEditingController field() =>
          tester.widget<TextField>(cell).controller!;

      // With the caret at the end of `Tea`, Right has nowhere left to go.
      field().selection = const TextSelection.collapsed(offset: 3);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(field().text, '4');
      expect(field().selection.baseOffset, 0, reason: 'arrives at the start');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(field().text, 'Tea');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(field().text, 'a', reason: 'up to the header');

      // Up out of the header leaves the table, onto the line above it —
      // never into its hidden source.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(cell, findsNothing);
      expect(controllerOf(tester).selection.baseOffset, 'before\n'.length);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('table cell'),
      );

      // And Down from the line above walks back in.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(field().text, 'a');
    });

    testWidgets('Escape leaves the caret on the line under the table', (
      tester,
    ) async {
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |\n\nafter';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('table-cell-editor')), findsNothing);
      expect(
        controllerOf(tester).selection.baseOffset,
        body.indexOf('\n\nafter') + 1,
      );
    });

    testWidgets('undo straight after typing in a cell takes the typing back', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        debugDefaultTargetPlatformOverride = null;
      });
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |';
      String latest = body;
      await tester.pumpWidget(
        harness(body, onBodyChanged: (value) => latest = value),
      );
      await tester.pumpAndSettle();
      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 600));

      await tester.enterText(
        find.byKey(const ValueKey('table-cell-editor')),
        'Coffee',
      );
      await tester.pump();
      expect(latest, '| a | b |\n| --- | --- |\n| Coffee | 4 |');

      // Well inside the half second the history waits before it records a
      // change, which is when a controller's undo refuses to do anything.
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'windows');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'windows',
      );
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;

      expect(latest, body);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('table-cell-editor')))
            .controller!
            .text,
        'Tea',
      );
    });

    testWidgets('words typed under a table start a paragraph of their own', (
      tester,
    ) async {
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |\n';
      String? latest;
      await tester.pumpWidget(
        harness(
          body,
          autofocus: true,
          onBodyChanged: (value) => latest = value,
        ),
      );
      await tester.pumpAndSettle();
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.length,
      );
      await tester.pump();

      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '${body}x',
          selection: TextSelection.collapsed(offset: body.length + 1),
        ),
      );
      await tester.pumpAndSettle();
      // Straight under the last row, `x` would have been a third row.
      expect(latest, '$body\nx');
    });

    final handTyped = TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    });

    /// [body] open with the caret at its end.
    Future<HighlightingController> openAtEnd(
      WidgetTester tester,
      String body, {
      ValueChanged<String>? onBodyChanged,
    }) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        harness(body, autofocus: true, onBodyChanged: onBodyChanged),
      );
      await tester.pumpAndSettle();
      final controller = controllerOf(tester) as HighlightingController;
      controller.selection = TextSelection.collapsed(offset: body.length);
      await tester.pump();
      return controller;
    }

    /// One character at a time, as a phone's keyboard sends them.
    Future<void> typeByHand(
      WidgetTester tester,
      TextEditingController controller,
      String characters,
    ) async {
      for (final character in characters.split('')) {
        final value = controller.value;
        final at = value.selection.baseOffset;
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: value.text.replaceRange(at, at, character),
            selection: TextSelection.collapsed(offset: at + 1),
          ),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    int tablesIn(HighlightingController controller) =>
        controller.markdownFor(controller.text).tables.length;

    testWidgets('a separator row typed by hand becomes a table on leaving it', (
      tester,
    ) async {
      const header = 'Title\n| Item | Qty |\n';
      String? latest;
      final controller = await openAtEnd(
        tester,
        header,
        onBodyChanged: (value) => latest = value,
      );
      Future<void> type(String characters) =>
          typeByHand(tester, controller, characters);

      // `| --- | -` already finishes a table; the rest of the row stays on
      // its line, and nothing turns into a grid while it is typed.
      for (final character in '| --- | --- |'.split('')) {
        await type(character);
        expect(tablesIn(controller), 0, reason: 'after typing "$character"');
      }
      expect(latest, '$header| --- | --- |');

      await type('\n');
      expect(tablesIn(controller), 1);
      // A row typed under it joins the table once it is finished too.
      int rows() =>
          controller.markdownFor(controller.text).tables.single.rows.length;
      for (final character in '| Tea | 2'.split('')) {
        await type(character);
        expect(rows(), 1, reason: 'after typing "$character"');
      }
      await type(' |');
      expect(rows(), 2);
      await type('\n| Jam | 1 |');
      expect(latest, '$header| --- | --- |\n| Tea | 2 |\n| Jam | 1 |');
      expect(rows(), 3);

      // Moving the caret off the line finishes it too.
      const half = 'Title\n| A | B |\n| --- | -';
      controller.value = const TextEditingValue(
        text: 'Title\n| A | B |\n| --- |',
      );
      controller.selection = const TextSelection.collapsed(
        offset: half.length - 2,
      );
      await tester.pump();
      await type(' -');
      expect(controller.text, half);
      expect(tablesIn(controller), 0);
      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      expect(tablesIn(controller), 1);
    }, variant: handTyped);

    testWidgets(
      'a data row typed under a new table joins it once it is whole',
      (tester) async {
        const intro = 'Title\n';
        String? latest;
        final controller = await openAtEnd(
          tester,
          intro,
          onBodyChanged: (value) => latest = value,
        );
        Future<void> type(String characters) =>
            typeByHand(tester, controller, characters);
        int rows() =>
            controller.markdownFor(controller.text).tables.single.rows.length;

        await type('| a | b |\n');
        for (final character in '|---|---|'.split('')) {
          await type(character);
          expect(tablesIn(controller), 0, reason: 'after typing "$character"');
        }
        await type('\n');
        expect(rows(), 1);
        for (final character in '| 1 | 2'.split('')) {
          await type(character);
          expect(rows(), 1, reason: 'after typing "$character"');
        }
        // Its closing `|`, with the caret still at the end of the line.
        await type(' |');
        expect(rows(), 2);
        expect(
          controller
              .markdownFor(controller.text)
              .tables
              .single
              .rows
              .last
              .cells
              .map((cell) => cell.text),
          ['1', '2'],
        );
        expect(controller.selection.baseOffset, controller.text.length);
        expect(latest, '$intro| a | b |\n|---|---|\n| 1 | 2 |');
        // It stands just past the grid, level with the row it closed, rather
        // than among the row's hidden pipes at its start.
        final field = tester.state<NoteFieldState>(find.byType(NoteField));
        final caret = field.caretRectAt(controller.selection.extent)!;
        final row = controller
            .markdownFor(controller.text)
            .tables
            .single
            .rows
            .last;
        expect(caret.left, greaterThan(field.box!.size.width / 2));
        expect(
          caret.center.dy,
          greaterThan(field.lineTop(field.lines.lineAt(row.start))!),
        );

        await type('\n| 3 | 4 |');
        expect(rows(), 3);
        await type('\nTea');
        expect(rows(), 3);
        expect(
          latest,
          '$intro| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n\nTea',
        );
      },
      variant: handTyped,
    );

    testWidgets('a row typed short of a cell, or still open, stays text', (
      tester,
    ) async {
      const table = 'Title\n| a | b |\n|---|---|\n';
      final controller = await openAtEnd(tester, table);
      int rows() =>
          controller.markdownFor(controller.text).tables.single.rows.length;

      await typeByHand(tester, controller, '| 1 |');
      expect(rows(), 1);
      await typeByHand(tester, controller, r' 2 \|');
      expect(rows(), 1);
      await typeByHand(tester, controller, ' |');
      expect(rows(), 2);
      expect(controller.text, '$table| 1 | 2 \\| |');

      // Pasted with a cell to spare and no closing pipe, it is still open.
      final open = '${controller.text}\n| 3 | 4 | 5';
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: open,
          selection: TextSelection.collapsed(offset: open.length),
        ),
      );
      await tester.pumpAndSettle();
      expect(rows(), 2);
      await typeByHand(tester, controller, ' |');
      expect(rows(), 3);

      // An escaped backslash leaves the pipe after it a pipe.
      await typeByHand(tester, controller, '\n| 6 \\\\|');
      expect(rows(), 3);
      await typeByHand(tester, controller, ' 7 |');
      expect(rows(), 4);
      expect(
        controller.text,
        '$table| 1 | 2 \\| |\n| 3 | 4 | 5 |\n| 6 \\\\| 7 |',
      );
    }, variant: handTyped);

    testWidgets('a whole row pasted under a table joins it at once', (
      tester,
    ) async {
      const table = 'Title\n| a | b |\n|---|---|\n';
      final controller = await openAtEnd(tester, table);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '$table| 1 | 2 |',
          selection: TextSelection.collapsed(offset: table.length + 9),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        controller.markdownFor(controller.text).tables.single.rows.length,
        2,
      );
    }, variant: handTyped);

    testWidgets('a selection on a half-typed separator row keeps it text', (
      tester,
    ) async {
      const header = 'Title\n| A | B |\n| --- |';
      final controller = await openAtEnd(tester, header);
      await typeByHand(tester, controller, ' -');
      expect(tablesIn(controller), 0);

      // Selecting on the line, to fix a typo, is still typing it.
      final end = controller.text.length;
      controller.selection = TextSelection(
        baseOffset: end - 3,
        extentOffset: end - 1,
      );
      await tester.pump();
      expect(tablesIn(controller), 0);
      controller.selection = TextSelection.collapsed(offset: end);
      await tester.pump();
      expect(tablesIn(controller), 0);
      await typeByHand(tester, controller, '-- |');
      expect(controller.text, '$header --- |');
      expect(tablesIn(controller), 0);
    }, variant: handTyped);

    testWidgets("a collaborator's edit above a half-typed row keeps it text", (
      tester,
    ) async {
      const header = 'Title\n| A | B |\n| --- |';
      final controller = await openAtEnd(tester, header);
      await typeByHand(tester, controller, ' -');
      expect(tablesIn(controller), 0);

      // Words arriving above move the line without the writer leaving it.
      final mine = controller.text;
      controller.value = TextEditingValue(
        text: 'My $mine',
        selection: TextSelection.collapsed(offset: mine.length + 3),
      );
      await tester.pump();
      expect(tablesIn(controller), 0);
      await typeByHand(tester, controller, '-- |');
      expect(controller.text, 'My $header --- |');
      expect(tablesIn(controller), 0);
    }, variant: handTyped);

    testWidgets('words typed after a table that ends the note stay in sight', (
      tester,
    ) async {
      // No line after the last row: stepping out leaves the caret at its end.
      const body = 'Trip\n\n| a | b |\n| --- | --- |\n| Tea | 4 |';
      String? latest;
      await tester.pumpWidget(
        harness(
          body,
          autofocus: true,
          onBodyChanged: (value) => latest = value,
        ),
      );
      await tester.pumpAndSettle();
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.length,
      );
      await tester.pump();

      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '${body}x',
          selection: TextSelection.collapsed(offset: body.length + 1),
        ),
      );
      await tester.pumpAndSettle();
      expect(latest, '$body\n\nx');
    });

    testWidgets('a read-only table stays a grid without an editor', (
      tester,
    ) async {
      const body = '| a | b |\n| --- | --- |\n| Tea | 4 |';
      await tester.pumpWidget(harness(body, readOnly: true));
      await tester.pumpAndSettle();

      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('table-cell-editor')), findsNothing);
      expect(find.text('| Tea | 4 |'), findsNothing);
    });

    testWidgets('an active cell follows a remote edit before its table', (
      tester,
    ) async {
      const body = 'before\n\n| a | b |\n| --- | --- |\n| Tea | 4 |';
      const remote = 'remote\n$body';
      final editorKey = GlobalKey<NoteEditorState>();
      String? latest;
      await tester.pumpWidget(harness(body, editorKey: editorKey));
      await tester.pumpAndSettle();

      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('table-cell-editor')))
            .controller!
            .text,
        'Tea',
      );

      await tester.pumpWidget(
        harness(
          remote,
          editorKey: editorKey,
          onBodyChanged: (value) => latest = value,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('table-cell-editor')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('table-cell-editor')))
            .controller!
            .text,
        'Tea',
      );

      await tester.enterText(
        find.byKey(const ValueKey('table-cell-editor')),
        'Coffee',
      );
      await tester.pumpAndSettle();
      expect(latest, remote.replaceFirst('Tea', 'Coffee'));
    });

    testWidgets('the cell editor follows pointer scrolling', (tester) async {
      final body =
          '| a | b |\n| --- | --- |\n| Tea | 4 |\n\n'
          '${List.generate(50, (i) => 'line $i').join('\n')}';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();

      final rowStart = body.indexOf('| Tea');
      await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
      await tester.pumpAndSettle();
      final cell = find.byKey(const ValueKey('table-cell-editor'));
      final before = tester.getRect(cell);
      final mainField = find.descendant(
        of: find.byType(NoteEditor),
        matching: noteField,
      );
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position:
              tester.getRect(mainField).bottomCenter - const Offset(0, 20),
          scrollDelta: const Offset(0, 140),
        ),
      );
      await tester.pumpAndSettle();

      expect(cell, findsOneWidget);
      expect(tester.getRect(cell).top, lessThan(before.top));
    });

    testWidgets(
      'a phone keeps the cell and table controls above its keyboard',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        addTearDown(tester.view.reset);
        const body = '| a | b |\n| --- | --- |\n| Tea | 4 |';
        String? latest;
        await tester.pumpWidget(
          harness(body, onBodyChanged: (value) => latest = value),
        );
        await tester.pumpAndSettle();

        final rowStart = body.indexOf('| Tea');
        await tester.tapAt(centerOfRange(tester, rowStart, rowStart + 1));
        await tester.pumpAndSettle();

        final cell = find.byKey(const ValueKey('table-cell-editor'));
        expect(cell, findsOneWidget);
        expect(tester.getRect(cell).bottom, lessThanOrEqualTo(268));
        expect(
          find.byKey(const ValueKey('footer-table-add-row')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('footer-table-align-column')),
          findsOneWidget,
        );

        // A press on them is part of editing the cell, not a press elsewhere
        // that finishes it: the first one used to close the cell and do
        // nothing else.
        await tester.tap(find.byKey(const ValueKey('footer-table-add-row')));
        await tester.pumpAndSettle();
        expect(latest, '$body\n|  |  |');
        expect(cell, findsOneWidget);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'table cell');
      },
    );

    testWidgets('the caret never rests inside a table', (tester) async {
      const body = 'before\n\n| a | b |\n| --- | --- |\n| Tea | 4 |\n\nafter';
      await tester.pumpWidget(harness(body, autofocus: true));
      await tester.pumpAndSettle();
      final tableStart = body.indexOf('| a');
      final tableEnd = body.indexOf('\n\nafter');

      Future<int> caretAfterMovingTo(int park, int into) async {
        controllerOf(tester).selection = TextSelection.collapsed(offset: park);
        await tester.pump();
        controllerOf(tester).selection = TextSelection.collapsed(offset: into);
        await tester.pump();
        return controllerOf(tester).selection.baseOffset;
      }

      // Into a cell from above — a click on the grid — steps out below it.
      expect(await caretAfterMovingTo(0, body.indexOf('Tea')), tableEnd);

      // The `|---|` row is not a place either: nothing of it is drawn.
      expect(await caretAfterMovingTo(0, body.indexOf('---') + 1), tableEnd);

      // Coming from below, it steps out above rather than falling back in.
      expect(
        await caretAfterMovingTo(body.length, body.indexOf('4')),
        tableStart,
      );

      // The edges themselves stay usable, or there would be no way to write a
      // line above a table that starts a note.
      expect(await caretAfterMovingTo(0, tableEnd), tableEnd);
    });

    testWidgets('a table whose cells wrap pushes what follows it down', (
      tester,
    ) async {
      // Both cells are long, so the table's natural width is far wider than a
      // narrow column whether or not the results gutter collapses with it.
      const body =
          '| Notes | More notes |\n'
          '| --- | --- |\n'
          '| a sentence long enough that a narrow column must wrap it '
          '| and another sentence quite as long as the first one is |\n'
          '\n'
          'after';

      Future<double> afterAt(double width) async {
        // A fresh editor: the harness keys itself on the body, so the same note
        // would otherwise keep the state it had at the other width.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(harness(body, width: width));
        await tester.pumpAndSettle();
        return centerOf(tester, 'after').dy;
      }

      final wide = await afterAt(780);
      final narrow = await afterAt(420);

      expect(
        narrow,
        greaterThan(wide),
        reason:
            'the cells wrap in a narrow column, so the rows grow taller '
            'and the line under the table is pushed down',
      );
    });

    testWidgets('the caret steps over a line\'s hidden structure', (
      tester,
    ) async {
      const body = 'text\n## Title';
      await tester.pumpWidget(harness(body, autofocus: true));
      await tester.pumpAndSettle();

      // Landing in it — a click at the margin, say — puts it at the words.
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 5);
      await tester.pump();
      expect(controllerOf(tester).selection.baseOffset, 8);

      // Left from the words goes on to the line above, not into the `## `.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(controllerOf(tester).selection.baseOffset, 4);

      // And Right from there comes back to the words.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controllerOf(tester).selection.baseOffset, 8);
    });

    testWidgets('Backspace at the start of a heading takes the heading off', (
      tester,
    ) async {
      await tester.pumpWidget(harness('# Title', autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 2);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(controllerOf(tester).text, 'Title');
      expect(controllerOf(tester).selection.baseOffset, 0);
    });

    testWidgets('bold with nothing selected is for the next word typed', (
      tester,
    ) async {
      await tester.pumpWidget(harness('say ', autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 4);
      await tester.pump();

      await sendShortcut(
        tester,
        shortcutPrefs.bindingFor(ShortcutAction.formatBold)!,
      );
      await tester.pump();
      expect(controllerOf(tester).text, 'say ', reason: 'no `****` left');

      await typeAtCaret(tester, 'h');
      await typeAtCaret(tester, 'i');
      expect(controllerOf(tester).text, 'say **hi**');
      expect(styleOf(tester, 'hi').fontWeight, FontWeight.w600);

      // A space, then the key again: the next word is plain.
      await typeAtCaret(tester, ' ');
      await sendShortcut(
        tester,
        shortcutPrefs.bindingFor(ShortcutAction.formatBold)!,
      );
      await tester.pump();
      await typeAtCaret(tester, 'x');
      expect(controllerOf(tester).text, 'say **hi** x');
    });
  });
  group('formulas, code and HTML', () {
    /// Where the first box [needle] is drawn in sits on screen.
    Rect rectOf(WidgetTester tester, String needle) {
      final start = controllerOf(tester).text.indexOf(needle);
      final editable = NoteDriver(tester);
      final box = editable
          .boxesFor(
            TextSelection(
              baseOffset: start,
              extentOffset: start + needle.length,
            ),
          )
          .first;
      return Rect.fromPoints(
        editable.toGlobal(Offset(box.left, box.top)),
        editable.toGlobal(Offset(box.right, box.bottom)),
      );
    }

    testWidgets('a formula is drawn in place of its TeX, shown with the caret '
        'in it', (tester) async {
      const body = r'Area $\pi r^2$ here';
      await tester.pumpWidget(harness(body, autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      expect(find.byType(Math), findsOneWidget);
      expect(isHidden(tester, r'\pi'), isTrue);

      // The caret inside: the TeX as written, as code, where the formula was.
      controllerOf(tester).selection = TextSelection.collapsed(
        offset: body.indexOf('r^2'),
      );
      await tester.pump();
      expect(find.byType(Math), findsNothing);
      expect(isHidden(tester, r'\pi'), isFalse);
      expect(
        styleOf(tester, r'\pi').fontFamily,
        WritingFont.monospace.fontFamily,
      );

      // Typed in, it stays as written.
      await typeAtCaret(tester, '2');
      expect(controllerOf(tester).text, r'Area $\pi 2r^2$ here');
      expect(isHidden(tester, r'\pi'), isFalse);

      // Away from it, drawn again.
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      expect(find.byType(Math), findsOneWidget);
    });

    testWidgets('arrow keys walk through a formula\'s TeX, and it is drawn '
        'again past it', (tester) async {
      await tester.pumpWidget(harness(r'a $x$ b', autofocus: true));
      await tester.pumpAndSettle();
      controllerOf(tester).selection = const TextSelection.collapsed(offset: 1);
      await tester.pump();
      expect(find.byType(Math), findsOneWidget);

      // Against it and inside it, the caret is never somewhere unseen.
      for (var offset = 2; offset <= 5; offset++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(controllerOf(tester).selection.baseOffset, offset);
        expect(find.byType(Math), findsNothing, reason: 'at $offset');
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controllerOf(tester).selection.baseOffset, 6);
      expect(find.byType(Math), findsOneWidget);
    });

    testWidgets('the same formula twice is drawn twice', (tester) async {
      // flutter_math_fork keys each line it builds with a GlobalKey, so one
      // widget shown in two places is a key in two places.
      await tester.pumpWidget(harness(r'$x^2$ and again $x^2$'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsNWidgets(2));
    });

    testWidgets('TeX it cannot draw stays as written, as code', (tester) async {
      await tester.pumpWidget(harness(r'bad $\frac{a$ here'));
      await tester.pumpAndSettle();
      expect(find.byType(Math), findsNothing);
      expect(isHidden(tester, r'\frac'), isFalse);
      expect(
        styleOf(tester, r'\frac').fontFamily,
        WritingFont.monospace.fontFamily,
      );
    });

    testWidgets('dollar amounts stay words', (tester) async {
      await tester.pumpWidget(harness(r'Lunch $5 and coffee $10'));
      await tester.pumpAndSettle();
      expect(find.byType(Math), findsNothing);
      expect(isHidden(tester, r'$5'), isFalse);
      expect(
        styleOf(tester, r'$5').fontFamily,
        isNot(WritingFont.monospace.fontFamily),
      );
    });

    testWidgets('set apart, a formula takes a line of its own and results '
        'keep to theirs', (tester) async {
      const body = '1 + 1\n\$\$\n\\frac{a}{b}\n\$\$\n2 + 2';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      final formula = tester.getRect(find.byType(Math));
      final above = rectOf(tester, '1 + 1');
      final below = rectOf(tester, '2 + 2');
      expect(formula.top, greaterThanOrEqualTo(above.bottom));
      expect(formula.bottom, lessThanOrEqualTo(below.top));
      expect(formula.left, greaterThan(above.right), reason: 'it is centred');
      expect(
        tester.getCenter(chipWithText('4')).dy,
        closeTo(below.center.dy, 2),
        reason: 'the result is beside the line it belongs to',
      );
    });

    testWidgets('fenced code is coloured by its language, from the palette', (
      tester,
    ) async {
      const body =
          '```python\ndef total(xs):\n    return sum(xs)  # all\n```\n\n'
          '```nosuchlanguage\ndefine "it" # too\n```';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      final palette = KapyTheme.darkPalette;
      expect(styleOf(tester, 'def').color, palette.codeKeyword);
      expect(styleOf(tester, 'return').color, palette.codeKeyword);
      expect(styleOf(tester, 'sum').color, palette.codeBuiltIn);
      expect(styleOf(tester, 'total').color, palette.textPrimary);
      expect(styleOf(tester, 'total').fontWeight, FontWeight.w500);
      expect(styleOf(tester, '# all').color, palette.textTertiary);
      expect(styleOf(tester, '# all').fontStyle, FontStyle.italic);
      // A language it does not know is left as it is written.
      final plain = styleOf(tester, 'define');
      expect(styleOf(tester, '"it"').color, plain.color);
      expect(styleOf(tester, '# too').color, plain.color);
      expect(styleOf(tester, '# too').fontStyle, plain.fontStyle);
    });

    testWidgets('underline, superscript and subscript, their tags hidden', (
      tester,
    ) async {
      const body =
          'Note\n'
          'a <u>under</u> E = mc<sup>2</sup> and H<sub>3</sub>O x<sup>n</sup>';
      await tester.pumpWidget(harness(body));
      await tester.pumpAndSettle();
      expect(isHidden(tester, '<u>'), isTrue);
      expect(isHidden(tester, '</sup>'), isTrue);
      expect(styleOf(tester, 'under').decoration, TextDecoration.underline);
      // The handwritten face has raised and lowered figures of its own.
      expect(
        styleOf(tester, '2<').fontFeatures,
        contains(const FontFeature.enable('sups')),
      );
      expect(
        styleOf(tester, '3<').fontFeatures,
        contains(const FontFeature.enable('sinf')),
      );
      // But not letters, which are drawn smaller instead.
      expect(
        styleOf(tester, 'n<').fontSize,
        lessThan(styleOf(tester, 'x<').fontSize!),
      );
    });

    testWidgets('a <br> in a cell gives its row another line', (tester) async {
      Future<double> afterWith(String cell) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(harness('| a |\n| --- |\n| $cell |\n\nafter'));
        await tester.pumpAndSettle();
        return centerOf(tester, 'after').dy;
      }

      final one = await afterWith('one two');
      final two = await afterWith('one<br>two');
      final three = await afterWith('one<br>two<br>three');
      expect(two, greaterThan(one));
      expect(three - two, greaterThan(0));
      expect(three - two, closeTo(two - one, 1), reason: 'a line apiece');
    });

    // The blocks artboards: CYZ-0 in dark, and E7F-0's key pieces in light.
    group('blocks as on Paper', () {
      const dark =
          'SnowSEO Issues\n'
          '# Rank scoring\n'
          'Runs nightly; the [cron notes](https://cron.example) are in Shared. '
          'Keep `MAX_PAGES` under 500.\n'
          '```python\n'
          'def score(page, keywords):\n'
          '    # a title hit counts double\n'
          '    hits = sum(k in page.title for k in keywords) * 2\n'
          '    return hits + len(page.links) / 100\n'
          'label = "needs links" if score(p, kw) < 3 else "ok"\n'
          '```\n'
          '## Formulas\n'
          r'Click-through is $\frac{clicks}{shows}$, about 3.2% this week.'
          '\n'
          '\$\$\n'
          r'E[\mathrm{rank}] = \sum\nolimits_i p_i \cdot r_i'
          '\n'
          '\$\$\n'
          '## This week\n'
          '| Keyword | Rank | Change |\n'
          '| --- | ---: | ---: |\n'
          '| kapy notes | 3 | +2 |\n'
          '| calculator notes app | 11 | −1 |\n'
          '| markdown notes mac | 7 | +4 |\n'
          '\n'
          'Full report: https://app.openseo.so/s/_g7CLGiBVMgNALKe';
      const light =
          'Key pieces\n'
          '# Trip budget\n'
          'Flights are **booked**, hotels are *still open*. See '
          '[the shared sheet](https://sheet.example) and `TOTAL`.\n'
          '## Before we go\n'
          '- [x] Renew passports\n'
          '- [ ] Book Lisbon flights under ₹28,000\n'
          '- Lisbon, 4 nights\n'
          '  - Alfama walk on day 2\n'
          '    - Tram 28 early, before the queue\n'
          '1. Exchange €300\n'
          '2. Offline maps\n'
          '\n'
          '> Pack for rain, it is November.\n'
          '\n'
          '---\n'
          '### Split\n'
          '```python\n'
          'def score(page, keywords):\n'
          '    # a title hit counts double\n'
          '    hits = sum(k in page.title for k in keywords) * 2\n'
          '    return hits + len(page.links) / 100\n'
          'label = "needs links" if score(p, kw) < 3 else "ok"\n'
          '```';

      Future<void> pumpNote(
        WidgetTester tester,
        String note,
        Size size, {
        bool light = false,
      }) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          harness(note, light: light, writingFont: WritingFont.mixed),
        );
        await settleWithPageKapy(tester);
      }

      testWidgets('dark, as CYZ-0', (tester) async {
        await pumpNote(tester, dark, const Size(1013, 817));
        await expectLater(
          find.byType(NoteEditor),
          matchesGoldenFile('goldens/markdown_blocks_dark.png'),
        );
      });

      testWidgets('light, as E7F-0', (tester) async {
        await pumpNote(tester, light, const Size(720, 900), light: true);
        await expectLater(
          find.byType(NoteEditor),
          matchesGoldenFile('goldens/markdown_blocks_light.png'),
        );
      });

      testWidgets("a code block's header names its language and copies its "
          'code, and goes while the caret is in the block', (tester) async {
        final copied = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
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
        const note = 'Note\n```python\nx = 1\nprint(x)\n```\nafter';
        await pumpNote(tester, note, const Size(900, 600));

        final copy = find.byKey(const ValueKey('code-copy'));
        expect(find.text('python'), findsOneWidget);
        expect(copy, findsOneWidget);
        expect(
          tester.getRect(copy).bottom,
          lessThan(centerOf(tester, 'x = 1').dy),
        );

        await tester.tap(copy);
        await tester.pump();
        expect(copied, ['x = 1\nprint(x)']);
        await tester.pump(const Duration(seconds: 3));

        await tester.tapAt(centerOf(tester, 'x = 1'));
        await tester.pumpAndSettle();
        expect(copy, findsNothing);
      });
    });

    group("a code block's lines are set in from its panel", () {
      const fence = '\x60\x60\x60';
      const note = 'Note\n${fence}python\nx = 1\nprint(x)\n$fence\nafter';
      // Lines of the note: 2 is `x = 1`, 3 is `print(x)`, 5 is `after`.
      const inset = EditorMetrics.codeInset;

      Future<NoteDriver> pump(WidgetTester tester, [String body = note]) async {
        tester.view.physicalSize = const Size(900, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(harness(body, writingFont: WritingFont.mixed));
        await settleWithPageKapy(tester);
        return NoteDriver(tester);
      }

      int at(WidgetTester tester, String needle) =>
          controllerOf(tester).text.indexOf(needle);

      testWidgets('the code starts inset, the text around it does not', (
        tester,
      ) async {
        final field = await pump(tester);
        final code = field.boxesFor(
          TextSelection(
            baseOffset: at(tester, 'x = 1'),
            extentOffset: at(tester, 'x = 1') + 1,
          ),
        );
        final plain = field.boxesFor(
          TextSelection(
            baseOffset: at(tester, 'after'),
            extentOffset: at(tester, 'after') + 1,
          ),
        );
        expect(code.single.left, closeTo(inset, 0.5));
        expect(plain.single.left, closeTo(0, 0.5));
      });

      testWidgets(
        'the caret stands where the code is, not where the column starts',
        (tester) async {
          final field = await pump(tester);
          final start = at(tester, 'print(x)');
          final first = field.caretRect(TextPosition(offset: start));
          final later = field.caretRect(TextPosition(offset: start + 5));
          expect(first.left, closeTo(inset, 1.5));
          final advance = (later.left - first.left) / 5;
          expect(advance, greaterThan(4));
          final after = field.caretRect(
            TextPosition(offset: at(tester, 'after')),
          );
          expect(after.left, closeTo(0, 1.5));
        },
      );

      testWidgets('a tap lands on the character under it, and a tap in the '
          "inset or past the end lands at the line's ends", (tester) async {
        final field = await pump(tester);
        final controller = controllerOf(tester);
        final start = at(tester, 'print(x)');
        final end = start + 'print(x)'.length;
        final left = field.toGlobal(Offset.zero).dx;

        // The caret in the block shows its fences, which moves the lines,
        // so each tap finds its row afresh.
        double rowOf(int offset) =>
            centerOfRange(tester, offset, offset + 1).dy;

        await tester.tapAt(centerOfRange(tester, start + 3, start + 4));
        await tester.pump();
        expect(controller.selection.isCollapsed, isTrue);
        expect(controller.selection.baseOffset, anyOf(start + 3, start + 4));

        await tester.tapAt(Offset(left + 3, rowOf(start)));
        await tester.pump();
        expect(controller.selection.baseOffset, start);

        await tester.tapAt(Offset(left + 500, rowOf(start)));
        await tester.pump();
        expect(controller.selection.baseOffset, end);
      });

      testWidgets(
        'a drag selects across the lines, from the inset to past the end',
        (tester) async {
          final field = await pump(tester);
          final controller = controllerOf(tester);
          final first = at(tester, 'x = 1');
          final second = at(tester, 'print(x)');
          final left = field.toGlobal(Offset.zero).dx;

          final gesture = await tester.startGesture(
            Offset(left + 3, centerOfRange(tester, first, first + 1).dy),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump();
          await gesture.moveTo(
            Offset(left + 500, centerOfRange(tester, second, second + 1).dy),
          );
          await tester.pump();
          await gesture.up();
          await tester.pump();
          expect(controller.selection.start, first);
          expect(controller.selection.end, second + 'print(x)'.length);
        },
      );

      testWidgets('a selection handle points at the selected code, and the '
          'selection\'s boxes start in the inset', (tester) async {
        final field = await pump(tester);
        final start = at(tester, 'x = 1');
        final paragraph = field.state.layout.paragraphOf(2);
        final range = TextSelection(baseOffset: 0, extentOffset: 5);
        final width = field.columnWidth;
        final first = handlePointIn(
          paragraph,
          range,
          start: true,
          width: width,
        );
        final last = handlePointIn(
          paragraph,
          range,
          start: false,
          width: width,
        );
        expect(first.dx, closeTo(inset, 0.5));
        final box = field
            .boxesFor(TextSelection(baseOffset: start, extentOffset: start + 5))
            .single;
        expect(last.dx, closeTo(box.right, 0.5));
        expect(box.left, closeTo(inset, 0.5));
      });

      testWidgets(
        "at 125% zoom the code and the header's language start at the "
        'same x',
        (tester) async {
          tester.view.physicalSize = const Size(900, 600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            harness(
              note,
              editorTextScale: 1.25,
              writingFont: WritingFont.mixed,
            ),
          );
          await settleWithPageKapy(tester);
          final field = NoteDriver(tester);
          final start = at(tester, 'x = 1');
          final box = field
              .boxesFor(
                TextSelection(baseOffset: start, extentOffset: start + 1),
              )
              .single;
          final codeX = field.toGlobal(Offset(box.left, 0)).dx;
          final labelX = tester.getTopLeft(find.text('python')).dx;
          expect(labelX, closeTo(codeX, 0.75));
          expect(
            codeX - field.toGlobal(Offset.zero).dx,
            closeTo(inset * 1.25, 0.75),
          );
        },
      );

      group('a line longer than the panel scrolls sideways (KAP-739)', () {
        final long = List.filled(40, 'word').join(' ');
        final body = 'Note\n${fence}python\n$long\nend\n$fence\nafter';

        Offset onLong(NoteDriver field, WidgetTester tester, [int into = 4]) {
          final caret = field.caretRect(
            TextPosition(offset: at(tester, long) + into),
          );
          return field.toGlobal(Offset(caret.left + 1, caret.center.dy));
        }

        double leftOfLong(NoteDriver field, WidgetTester tester) => field
            .boxesFor(
              TextSelection(
                baseOffset: at(tester, long),
                extentOffset: at(tester, long) + 1,
              ),
            )
            .single
            .left;

        // KAP-1052: a cut line ran past the panel's edge with nothing to
        // say it went on.
        testWidgets('a cut line fades out at each edge it goes on past, and '
            'a whole one does not', (tester) async {
          final field = await pump(tester, body);
          final layout = field.state.layout;
          final block = layout.sideBlockOf(2)!;
          List<String> fades(int index) {
            final line = tester.allRenderObjects
                .whereType<RenderNoteLine>()
                .firstWhere((line) => line.line == index && line.hasSize);
            final canvas = TestRecordingCanvas();
            line.paint(TestRecordingPaintingContext(canvas), Offset.zero);
            return [
              for (final call in canvas.invocations)
                if (call.invocation.memberName == #drawRect &&
                    (call.invocation.positionalArguments[1] as Paint)
                            .blendMode ==
                        BlendMode.dstOut)
                  (call.invocation.positionalArguments[0] as Rect).left <
                          inset + 1
                      ? 'left'
                      : 'right',
            ];
          }

          expect(fades(2), ['right']);
          expect(fades(3), isEmpty, reason: 'end is whole');
          layout.scrollSideways(block, 40);
          await tester.pump();
          expect(fades(2), ['left', 'right']);
          layout.scrollSideways(block, layout.sideExtent(block));
          await tester.pump();
          expect(fades(2), ['left']);
        });

        testWidgets('it stays on one row, starting in the inset', (
          tester,
        ) async {
          final field = await pump(tester, body);
          final rows = field.state.layout.paragraphOf(2).computeLineMetrics();
          expect(rows, hasLength(1));
          expect(rows.single.left, closeTo(inset, 0.5));
          final block = field.state.layout.sideBlockOf(2)!;
          expect(field.state.layout.sideBlockOf(3), block);
          expect(field.state.layout.sideBlockOf(5), isNull);
          expect(field.state.layout.sideExtent(block), greaterThan(100));
        });

        testWidgets(
          'a wheel turned with Shift scrolls the block, and only it',
          (tester) async {
            final field = await pump(tester, body);
            final layout = field.state.layout;
            final block = layout.sideBlockOf(2)!;
            final after = field.boxesFor(
              TextSelection(
                baseOffset: at(tester, 'after'),
                extentOffset: at(tester, 'after') + 1,
              ),
            );
            final mouse = TestPointer(1, PointerDeviceKind.mouse);
            await tester.sendEventToBinding(mouse.hover(onLong(field, tester)));
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
            await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
            await tester.pump();
            expect(layout.sideScrolled(block), closeTo(120, 0.5));
            expect(leftOfLong(field, tester), closeTo(inset - 120, 0.5));
            final afterNow = field.boxesFor(
              TextSelection(
                baseOffset: at(tester, 'after'),
                extentOffset: at(tester, 'after') + 1,
              ),
            );
            expect(afterNow.single.left, after.single.left);

            await tester.sendEventToBinding(
              mouse.scroll(const Offset(-5000, 0)),
            );
            await tester.pump();
            expect(layout.sideScrolled(block), 0);
            await tester.sendEventToBinding(
              mouse.scroll(const Offset(5000, 0)),
            );
            await tester.pump();
            expect(layout.sideScrolled(block), layout.sideExtent(block));
          },
        );

        testWidgets('a click on scrolled code puts the caret where it lands', (
          tester,
        ) async {
          final field = await pump(tester, body);
          final layout = field.state.layout;
          final block = layout.sideBlockOf(2)!;
          layout.scrollSideways(block, 200);
          await tester.pump();
          expect(layout.sideScrolled(block), 200);

          final target = at(tester, long) + 60;
          final caret = field.caretRect(TextPosition(offset: target));
          expect(caret.left, inInclusiveRange(0, field.columnWidth));
          final gesture = await tester.startGesture(
            field.toGlobal(Offset(caret.left + 1, caret.center.dy)),
            kind: PointerDeviceKind.mouse,
          );
          await gesture.up();
          await tester.pumpAndSettle();
          expect(field.value.selection.baseOffset, target);
          expect(layout.sideScrolled(block), 200);
        });

        /// The columns of the long line that hold anything but the panel's
        /// colour, inside its 1px border, as the screen draws them.
        Future<List<int>> inkOnLong(
          WidgetTester tester,
          NoteDriver field,
        ) async {
          final panel = tester.element(noteField).palette.codePanel;
          final first = field
              .boxesFor(
                TextSelection(
                  baseOffset: at(tester, long),
                  extentOffset: at(tester, long) + 1,
                ),
              )
              .single;
          final top = field.toGlobal(Offset(0, first.top + 2));
          final bottom = field.toGlobal(Offset(0, first.bottom - 2));
          final left = field.toGlobal(Offset.zero).dx;
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byType(RepaintBoundary).first,
          );
          final origin = boundary.localToGlobal(Offset.zero);
          final image = await tester.runAsync(boundary.toImage);
          final data = await tester.runAsync(image!.toByteData);
          bool inked(int x, int y) {
            final at =
                ((y - origin.dy.round()) * image.width +
                    (left.round() + x - origin.dx.round())) *
                4;
            return data!.getUint8(at) != (panel.toARGB32() >> 16) & 0xFF ||
                data.getUint8(at + 1) != (panel.toARGB32() >> 8) & 0xFF ||
                data.getUint8(at + 2) != panel.toARGB32() & 0xFF;
          }

          return [
            for (var x = 2; x < field.columnWidth.floor() - 2; x++)
              if ([
                for (var y = top.dy.round(); y < bottom.dy.round(); y++) y,
              ].any((y) => inked(x, y)))
                x,
          ];
        }

        testWidgets(
          'scrolled sideways, the code keeps the padding on both sides',
          (tester) async {
            AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
            addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
            final field = await pump(tester, body);
            final layout = field.state.layout;
            final block = layout.sideBlockOf(2)!;

            layout.scrollSideways(block, 200);
            await tester.pump();
            final scrolled = await inkOnLong(tester, field);
            expect(scrolled, isNotEmpty);
            expect(
              scrolled.first,
              greaterThanOrEqualTo(inset.floor()),
              reason: 'no writing in the padding on the left',
            );

            layout.scrollSideways(block, 100000);
            await tester.pump();
            final end = await inkOnLong(tester, field);
            expect(end.first, greaterThanOrEqualTo(inset.floor()));
            expect(
              end.last,
              lessThanOrEqualTo((field.columnWidth - inset).ceil()),
              reason: 'no writing in the padding on the right at the end',
            );
          },
          variant: TargetPlatformVariant.desktop(),
        );

        testWidgets(
          'the caret at the end of a long line shows whole beside the padding',
          (tester) async {
            AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
            addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
            final field = await pump(tester, body);
            await tester.tapAt(onLong(field, tester));
            await tester.pump();
            field.controller.selection = TextSelection.collapsed(
              offset: at(tester, long) + long.length,
            );
            await tester.pump();
            final column = field.columnWidth;
            final shown = await inkOnLong(tester, field);
            expect(
              shown.where((x) => x > column - inset.ceil()),
              isNotEmpty,
              reason: 'the caret reaches into the right padding',
            );
          },
          variant: const TargetPlatformVariant({
            TargetPlatform.linux,
            TargetPlatform.windows,
          }),
        );

        testWidgets('a wheel without Shift leaves the block where it is', (
          tester,
        ) async {
          final field = await pump(tester, body);
          final layout = field.state.layout;
          final mouse = TestPointer(1, PointerDeviceKind.mouse);
          await tester.sendEventToBinding(mouse.hover(onLong(field, tester)));
          await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
          await tester.pump();
          expect(layout.sideScrolled(layout.sideBlockOf(2)!), 0);
        });

        testWidgets('a finger dragged sideways over the code scrolls it', (
          tester,
        ) async {
          final field = await pump(tester, body);
          final layout = field.state.layout;
          final block = layout.sideBlockOf(2)!;
          final from = onLong(field, tester, 30);
          final gesture = await tester.startGesture(
            from,
            kind: PointerDeviceKind.touch,
          );
          for (var i = 1; i <= 50; i++) {
            await gesture.moveTo(from - Offset(4.0 * i, 0));
            await tester.pump(const Duration(milliseconds: 8));
          }
          await gesture.up();
          await tester.pumpAndSettle();
          expect(layout.sideScrolled(block), greaterThan(150));
          expect(field.value.text, body);
        });

        testWidgets('its scrollbar shows on hover and drags the block', (
          tester,
        ) async {
          final field = await pump(tester, body);
          final layout = field.state.layout;
          final block = layout.sideBlockOf(2)!;
          final line = onLong(field, tester);
          ({int block, double ratio})? barAt(Offset where) =>
              layout.sideBarAt(where);
          Offset? findBar() {
            for (var y = line.dy; y < line.dy + 6 * field.rowHeight; y++) {
              for (final x in [line.dx, line.dx + 8, line.dx + 20]) {
                if (barAt(Offset(x, y)) != null) return Offset(x, y);
              }
            }
            return null;
          }

          expect(findBar(), isNull);
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: line);
          await mouse.moveTo(line + const Offset(1, 0));
          await tester.pump();
          final bar = findBar();
          expect(bar, isNotNull);
          expect(barAt(bar!)!.block, block);

          final selection = field.value.selection;
          await mouse.moveTo(bar);
          await mouse.down(bar);
          await tester.pump();
          for (var i = 1; i <= 5; i++) {
            await mouse.moveTo(bar + Offset(10.0 * i, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await mouse.up();
          await tester.pumpAndSettle();
          expect(layout.sideScrolled(block), greaterThan(50));
          expect(field.value.selection, selection);

          await mouse.moveTo(
            field.toGlobal(
              field.caretRect(TextPosition(offset: at(tester, 'after'))).center,
            ),
          );
          await tester.pump();
          expect(findBar(), isNull);
        });

        testWidgets('the caret moved past the panel brings its spot in view', (
          tester,
        ) async {
          final field = await pump(tester, body);
          final layout = field.state.layout;
          final block = layout.sideBlockOf(2)!;
          field.controller.selection = TextSelection.collapsed(
            offset: at(tester, long) + long.length,
          );
          await tester.pumpAndSettle();
          expect(layout.sideScrolled(block), greaterThan(0));
          final caret = field.caretRect(
            TextPosition(offset: at(tester, long) + long.length),
          );
          expect(caret.left, lessThanOrEqualTo(field.columnWidth));
          expect(caret.left, greaterThanOrEqualTo(0));
          field.controller.selection = TextSelection.collapsed(
            offset: at(tester, long),
          );
          await tester.pumpAndSettle();
          expect(layout.sideScrolled(block), 0);
        });
        testWidgets(
          'a line made or taken away just above it keeps it scrolled',
          (tester) async {
            final field = await pump(
              tester,
              'Note\nabove\n${fence}python\n$long\nend\n$fence\nafter',
            );
            final layout = field.state.layout;
            final mouse = TestPointer(1, PointerDeviceKind.mouse);
            await tester.sendEventToBinding(mouse.hover(onLong(field, tester)));
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
            await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
            await tester.pump();
            expect(
              layout.sideScrolled(layout.sideBlockOf(3)!),
              closeTo(120, 0.5),
            );

            Future<void> edit(int at, int removed, String typed) async {
              field.controller.value = TextEditingValue(
                text: field.value.text.replaceRange(at, at + removed, typed),
                selection: TextSelection.collapsed(offset: at + typed.length),
              );
              await tester.pumpAndSettle();
            }

            // ↵ at the end of the line above the fence, then ⌫ back.
            await edit(at(tester, 'above') + 5, 0, '\n');
            expect(
              layout.sideScrolled(layout.sideBlockOf(4)!),
              closeTo(120, 0.5),
            );
            expect(leftOfLong(field, tester), closeTo(inset - 120, 0.5));
            await edit(at(tester, 'above') + 5, 1, '');
            expect(
              layout.sideScrolled(layout.sideBlockOf(3)!),
              closeTo(120, 0.5),
            );
            // The line above taken away altogether.
            await edit(at(tester, 'above'), 6, '');
            expect(
              layout.sideScrolled(layout.sideBlockOf(2)!),
              closeTo(120, 0.5),
            );
            expect(leftOfLong(field, tester), closeTo(inset - 120, 0.5));
          },
        );
      });
    });

    group('as a golden', () {
      const note =
          '# Formulas, code and underline\n'
          '\n'
          r'The area of a circle is $\pi r^2$, and lunch was $5 or $10.'
          '\n'
          '\n'
          '\$\$\n'
          r'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}'
          '\n'
          '\$\$\n'
          '\n'
          r'TeX that does not parse stays as written: $\frac{a$'
          '\n'
          '\n'
          '<u>Underlined</u>, E = mc<sup>2</sup>, H<sub>2</sub>O and '
          '2<sup>n</sup>\n'
          '\n'
          '```python\n'
          'def area(r):\n'
          '    # a circle\n'
          '    return 3.14159 * r ** 2  # "pi r squared"\n'
          '```\n'
          '\n'
          '| Constant | Value |\n'
          '| --- | --- |\n'
          '| Speed of light | 299 792 458<br>metres a second |\n'
          r'| $c^2$ | <u>squared</u> |'
          '\n'
          '\n'
          '5 + 3';

      Future<void> pumpNote(
        WidgetTester tester, {
        bool light = false,
        bool focused = false,
      }) async {
        tester.view.physicalSize = const Size(900, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          harness(note, light: light, autofocus: focused),
        );
        await settleWithPageKapy(tester);
      }

      testWidgets('dark', (tester) async {
        await pumpNote(tester);
        await expectLater(
          find.byType(NoteEditor),
          matchesGoldenFile('goldens/markdown_rendering_dark.png'),
        );
      });

      testWidgets('light', (tester) async {
        await pumpNote(tester, light: true);
        await expectLater(
          find.byType(NoteEditor),
          matchesGoldenFile('goldens/markdown_rendering_light.png'),
        );
      });

      testWidgets('dark, the caret in a formula set apart', (tester) async {
        await pumpNote(tester, focused: true);
        controllerOf(tester).selection = TextSelection.collapsed(
          offset: note.indexOf(r'\frac{-b'),
        );
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(NoteEditor),
          matchesGoldenFile('goldens/markdown_rendering_revealed_dark.png'),
        );
      });
    });
  });

  group('the note title', () {
    const note =
        'Lisbon trip budget\n'
        'Flights for two, in April.\n'
        '# Days\n'
        '## Getting there\n'
        '### Trains\n'
        'flights = 412 eur';

    for (final light in [true, false]) {
      final theme = light ? 'light' : 'dark';

      for (final (view, readOnly, phone) in [
        ('editor', false, false),
        ('read_only', true, false),
        ('phone', false, true),
      ]) {
        testWidgets('in Newsreader, $view, $theme', (tester) async {
          if (phone) {
            AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
            addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
          }
          tester.view.physicalSize = phone
              ? const Size(390, 420)
              : const Size(720, 460);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            harness(
              note,
              light: light,
              readOnly: readOnly,
              writingFont: WritingFont.clean,
              phone: phone,
            ),
          );
          await settleWithPageKapy(tester);
          await expectLater(
            find.byType(NoteEditor),
            matchesGoldenFile('goldens/note_title_${view}_$theme.png'),
          );
        });
      }
    }
  });
}
