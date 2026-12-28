import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kLongPressTimeout;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/card_mover.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'test_fonts.dart';

const anchor = NoteAttachmentRef.placeholder;

late CalcEngine engine;
late ShortcutPrefs shortcutPrefs;
late Directory tempDir;
late BlobStore store;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'card-move-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

NoteVoiceRef voice(int offset, String name) => NoteVoiceRef(
  offset: offset,
  hash: name,
  key: Uint8List(32),
  bytes: 2048,
  durationMs: 10000,
  peaks: Uint8List.fromList(List.generate(100, (i) => 40 + i % 60)),
  summary: VoiceSummary(engine: 'test', at: 1, title: name, points: const []),
);

/// Each voice ref in [body], in order, named by [names].
List<NoteAttachmentRef> voices(String body, List<String> names) {
  final refs = <NoteAttachmentRef>[];
  var at = -1;
  for (final name in names) {
    at = body.indexOf(anchor, at + 1);
    refs.add(voice(at, name));
  }
  return refs;
}

/// The note as the store has it: its text, with each card written as its
/// name in brackets.
String shown(String body, List<NoteAttachmentRef> refs) {
  final out = StringBuffer();
  for (var i = 0; i < body.length; i++) {
    final ref = refs.where((ref) => ref.offset == i).firstOrNull;
    out.write(ref == null ? body[i] : '[${ref.hash}]');
  }
  return out.toString();
}

class Saved {
  String body = '';
  List<NoteAttachmentRef> refs = const [];
  String get text => shown(body, refs);
}

Widget harness(
  String body,
  List<NoteAttachmentRef> refs,
  Saved saved, {
  bool readOnly = false,
  double height = 800,
}) {
  saved
    ..body = body
    ..refs = refs;
  return MaterialApp(
    theme: KapyTheme.light(),
    home: Scaffold(
      body: SizedBox(
        height: height,
        child: NoteEditor(
          noteId: 'test',
          initialBody: body,
          initialAttachments: refs,
          images: store,
          engine: engine,
          highlighter: Highlighter(engine.registry),
          resultsVisible: true,
          readOnly: readOnly,
          writingFont: WritingFont.handwritten,
          shortcuts: shortcutPrefs,
          onDocumentChanged: (body, formats, refs, _) => saved
            ..body = body
            ..refs = refs,
          onSettingsPressed: () {},
        ),
      ),
    ),
  );
}

Finder chip(String name) => find.byWidgetPredicate(
  (widget) => widget is NoteVoiceChip && widget.ref.hash == name,
);

Finder get lifted => find.byKey(const ValueKey('card-lifted'));
Finder get dropLine => find.byKey(const ValueKey('card-drop-line'));

/// The top of [line] of the note, on the screen.
double lineTop(WidgetTester tester, int line) {
  final field = tester.state<NoteFieldState>(noteField);
  return field.box!.localToGlobal(Offset(0, field.lineTop(line)!)).dy;
}

/// Holds the card called [name] until it lifts.
Future<TestGesture> hold(WidgetTester tester, String name) async {
  final gesture = await tester.startGesture(tester.getCenter(chip(name)));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  return gesture;
}

Future<void> undoKeys(WidgetTester tester, {bool redo = false}) async {
  await tester.sendKeyDownEvent(
    LogicalKeyboardKey.controlLeft,
    platform: 'windows',
  );
  if (redo) {
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.shiftLeft,
      platform: 'windows',
    );
  }
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'windows');
  if (redo) {
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.shiftLeft,
      platform: 'windows',
    );
  }
  await tester.sendKeyUpEvent(
    LogicalKeyboardKey.controlLeft,
    platform: 'windows',
  );
  await tester.pump();
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    engine = CalcEngine();
    tempDir = await Directory.systemTemp.createTemp('kapy-card-move');
    store = BlobStore(directory: tempDir);
    shortcutPrefs = ShortcutPrefs(_MemoryStore())..load();
  });

  tearDownAll(() => tempDir.delete(recursive: true));

  group('moving a card line', () {
    const body = 'Title\n$anchor\nWords\nMore\n';
    final refs = [voice(6, 'a')];

    test('takes the card past the lines between, and nothing else', () {
      final down = moveCardLine(body, refs, line: 1, gap: 4)!;
      expect(shown(down.body, down.attachments), 'Title\nWords\nMore\n[a]\n');
      final up = moveCardLine(body, refs, line: 1, gap: 0)!;
      expect(shown(up.body, up.attachments), '[a]\nTitle\nWords\nMore\n');
      expect(down.map(body.indexOf('More')), down.body.indexOf('More'));
      expect(up.map(body.indexOf('Words') + 2), up.body.indexOf('Words') + 2);
    });

    test(
      'goes nowhere next to itself, past the end, or from a shared line',
      () {
        expect(moveCardLine(body, refs, line: 1, gap: 1), isNull);
        expect(moveCardLine(body, refs, line: 1, gap: 2), isNull);
        expect(moveCardLine(body, refs, line: 1, gap: 5), isNull);
        expect(moveCardLine(body, refs, line: 0, gap: 3), isNull);
        expect(cardLineOf('a$anchor\n', 1), isNull);
        expect(cardLineOf('$anchor$anchor\n', 0), isNull);
        expect(cardLineOf(body, 6), 1);
        expect(lastCardGap(body), 4);
        expect(lastCardGap('a\nb'), 2);
      },
    );

    test('two cards trading places leave the text as it was', () {
      const pair = '$anchor\n$anchor\n';
      final moved = moveCardLine(
        pair,
        [voice(0, 'a'), voice(2, 'b')],
        line: 0,
        gap: 2,
      )!;
      expect(moved.body, pair);
      expect(shown(moved.body, moved.attachments), '[b]\n[a]\n');
    });
  });

  group('the title over a card', () {
    const sanjay = '$anchor\nOkay so for the solar.\n';

    testWidgets('a read-only note with an empty line over its card keeps '
        'only that line over it, with no room for a title', (tester) async {
      Future<double> cardTop(String body) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          harness(body, voices(body, ['solar']), Saved(), readOnly: true),
        );
        await tester.pump();
        return tester.getTopLeft(chip('solar')).dy;
      }

      final top = await cardTop(sanjay);
      final row = lineTop(tester, 2) - lineTop(tester, 1);
      expect(await cardTop('\n$sanjay'), closeTo(top + row, 0.5));
    });

    test('the note keeps its name from its words until it has a title', () {
      Note note(String body) => Note(
        id: 'n',
        body: body,
        attachments: [voice(body.indexOf(anchor), 'Solar meter')],
        createdAt: DateTime(2025),
        updatedAt: DateTime(2025),
      );
      expect(note(sanjay).title, 'Okay so for the solar.');
      expect(note('\n$sanjay').title, 'Okay so for the solar.');
      expect(note('Solar\n$sanjay').title, 'Solar');
      expect(note('\n$anchor\n').title, 'Solar meter');
    });

    testWidgets('a tap over the card opens an empty first line, with the '
        "caret in it, and what's typed there is the title", (tester) async {
      final saved = Saved();
      await tester.pumpWidget(
        harness(sanjay, voices(sanjay, ['solar']), saved),
      );
      await tester.pump();
      expect(find.text(Note.untitled), findsOneWidget);
      final cardTop = tester.getTopLeft(chip('solar')).dy;

      await tester.tap(find.byKey(const ValueKey('title-above-card')));
      await tester.pump();
      expect(saved.text, '\n[solar]\nOkay so for the solar.\n');
      expect(
        NoteDriver(tester).value.selection,
        const TextSelection.collapsed(offset: 0),
      );
      expect(find.text(Note.untitled), findsOneWidget);
      expect(tester.getTopLeft(chip('solar')).dy, cardTop);

      tester.state<NoteFieldState>(noteField).takeTyping('Solar');
      await tester.pump();
      expect(saved.text, 'Solar\n[solar]\nOkay so for the solar.\n');
      expect(find.text(Note.untitled), findsNothing);
      expect(tester.getTopLeft(chip('solar')).dy, cardTop);
    });

    testWidgets('a note started by recording opens as a new note does: its '
        'title line first, the recording under it', (tester) async {
      const recorded = '$anchor\n';
      final saved = Saved();
      await tester.pumpWidget(
        harness(recorded, voices(recorded, ['take']), saved),
      );
      await tester.pump();
      final hint = tester.getRect(find.text(Note.untitled));
      expect(
        hint.bottom,
        lessThanOrEqualTo(tester.getTopLeft(chip('take')).dy),
      );

      await tester.tap(find.byKey(const ValueKey('title-above-card')));
      await tester.pump();
      expect(tester.getRect(find.text(Note.untitled)), hint);
      expect(saved.text, '\n[take]\n');
    });

    testWidgets('a note only read has no title to add', (tester) async {
      await tester.pumpWidget(
        harness(sanjay, voices(sanjay, ['solar']), Saved(), readOnly: true),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('title-above-card')), findsNothing);
      expect(find.text(Note.untitled), findsNothing);
    });
  });

  group('on a phone', () {
    final haptics = <String>[];
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      haptics.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments as String);
            }
            return null;
          });
    });
    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    const body = 'Plan\n$anchor\nFirst words\nSecond words\n$anchor\n';
    List<NoteAttachmentRef> refs() => voices(body, ['a', 'b']);

    testWidgets('holding a card lifts it, and dragging it moves it between '
        'lines with a line where it will land', (tester) async {
      final saved = Saved();
      await tester.pumpWidget(harness(body, refs(), saved));
      await tester.pump();

      final gesture = await hold(tester, 'b');
      expect(lifted, findsOneWidget);
      expect(haptics, contains('HapticFeedbackType.mediumImpact'));

      final x = tester.getCenter(chip('b')).dx;
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      await gesture.moveTo(Offset(x, lineTop(tester, 2) + 4));
      await tester.pump();
      expect(dropLine, findsOneWidget);
      expect(
        tester.getTopLeft(dropLine).dy,
        closeTo(lineTop(tester, 2) - 1, 1),
      );
      expect(haptics, contains('HapticFeedbackType.selectionClick'));
      expect(
        tester.getRect(lifted).overlaps(tester.getRect(dropLine)),
        isFalse,
      );
      expect(
        tester.widget<DecoratedBox>(dropLine).decoration,
        isA<BoxDecoration>().having(
          (box) => box.color,
          'color',
          tester.element(dropLine).palette.selectedBorder,
        ),
      );

      await gesture.up();
      await tester.pump();
      expect(lifted, findsNothing);
      expect(saved.text, 'Plan\n[a]\n[b]\nFirst words\nSecond words\n');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a carried card is felt once at the hold, once at each new '
        'line, and once landing; let go where it was, only the hold', (
      tester,
    ) async {
      await tester.pumpWidget(harness(body, refs(), Saved()));
      await tester.pump();

      var gesture = await hold(tester, 'b');
      expect(haptics, ['HapticFeedbackType.mediumImpact']);
      final x = tester.getCenter(chip('b')).dx;
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      await gesture.moveTo(Offset(x, lineTop(tester, 2) + 4));
      await tester.pump();
      expect(haptics, [
        'HapticFeedbackType.mediumImpact',
        'HapticFeedbackType.selectionClick',
      ]);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics, [
        'HapticFeedbackType.mediumImpact',
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.lightImpact',
      ]);

      haptics.clear();
      gesture = await hold(tester, 'a');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics, ['HapticFeedbackType.mediumImpact']);
    });

    testWidgets('letting go where it was picked up shows its menu, where '
        'Remove still works', (tester) async {
      final saved = Saved();
      await tester.pumpWidget(harness(body, refs(), saved));
      await tester.pump();

      final gesture = await hold(tester, 'a');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(lifted, findsNothing);
      expect(find.text('Move up'), findsNothing);
      expect(find.text('Move down'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(saved.text, 'Plan\n\nFirst words\nSecond words\n[b]\n');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a card never goes over the title: the one under it has no '
        'Move up, and one dragged over the title lands under it', (
      tester,
    ) async {
      final saved = Saved();
      await tester.pumpWidget(harness(body, refs(), saved));
      await tester.pump();

      final menu = await hold(tester, 'b');
      await menu.up();
      await tester.pumpAndSettle();
      expect(find.text('Move up'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      final gesture = await hold(tester, 'b');
      final x = tester.getCenter(chip('b')).dx;
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      await gesture.moveTo(Offset(x, lineTop(tester, 0) + 2));
      await tester.pump();
      expect(
        tester.getTopLeft(dropLine).dy,
        closeTo(lineTop(tester, 1) - 1, 1),
      );
      await gesture.up();
      await tester.pump();
      expect(saved.text, 'Plan\n[b]\n[a]\nFirst words\nSecond words\n');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Move up and Move down move it a line at a time', (
      tester,
    ) async {
      final saved = Saved();
      await tester.pumpWidget(harness(body, refs(), saved));
      await tester.pump();

      Future<void> choose(String name, String item) async {
        final gesture = await hold(tester, name);
        await gesture.up();
        await tester.pumpAndSettle();
        await tester.tap(find.text(item));
        await tester.pumpAndSettle();
      }

      await choose('a', 'Move down');
      expect(saved.text, 'Plan\nFirst words\n[a]\nSecond words\n[b]\n');
      await choose('b', 'Move up');
      expect(saved.text, 'Plan\nFirst words\n[a]\n[b]\nSecond words\n');
      await choose('a', 'Move up');
      expect(saved.text, 'Plan\n[a]\nFirst words\n[b]\nSecond words\n');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a screen reader moves it with Move up and Move down', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final saved = Saved();
      await tester.pumpWidget(harness(body, refs(), saved));
      await tester.pump();
      List<String?> actionsOf(String name) => tester
          .getSemantics(chip(name))
          .getSemanticsData()
          .customSemanticsActionIds!
          .map(CustomSemanticsAction.getAction)
          .map((action) => action!.label)
          .toList();
      expect(actionsOf('a'), containsAll(['Move down', 'Remove voice note']));
      expect(actionsOf('a'), isNot(contains('Move up')));
      expect(actionsOf('b'), contains('Move up'));
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a plain scroll over a card still scrolls the note', (
      tester,
    ) async {
      final long =
          'Plan\n$anchor\n${List.generate(60, (i) => 'Line $i').join('\n')}\n';
      final saved = Saved();
      await tester.pumpWidget(
        harness(long, voices(long, ['a']), saved, height: 500),
      );
      await tester.pump();
      final scroll = tester
          .state<NoteFieldState>(noteField)
          .widget
          .scrollController;
      expect(scroll.offset, 0);

      await tester.dragFrom(tester.getCenter(chip('a')), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(100));
      expect(lifted, findsNothing);
      expect(saved.text, long.replaceFirst(anchor, '[a]'));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('held near the bottom, the note scrolls under it', (
      tester,
    ) async {
      final long =
          'Plan\n$anchor\n${List.generate(60, (i) => 'Line $i').join('\n')}\n';
      final saved = Saved();
      await tester.pumpWidget(
        harness(long, voices(long, ['a']), saved, height: 500),
      );
      await tester.pump();
      final scroll = tester
          .state<NoteFieldState>(noteField)
          .widget
          .scrollController;

      final gesture = await hold(tester, 'a');
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(const Offset(200, 495));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(scroll.offset, greaterThan(100));
      await gesture.up();
      await tester.pump();
      final card = saved.body.indexOf(anchor);
      expect(
        '\n'.allMatches(saved.body.substring(0, card)).length,
        greaterThan(10),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a cancelled hold puts it back as it was', (tester) async {
      final saved = Saved();
      await tester.pumpWidget(harness(body, refs(), saved));
      await tester.pump();
      final gesture = await hold(tester, 'b');
      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(lifted, findsNothing);
      expect(find.text('Move up'), findsNothing);
      expect(saved.text, 'Plan\n[a]\nFirst words\nSecond words\n[b]\n');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('on a computer', () {
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    });
    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
    });

    const body = 'Plan\n$anchor\nFirst words\nSecond words\n$anchor\n';

    testWidgets('the mouse drags a card to another line, and Undo and Redo '
        'take it back and forth', (tester) async {
      final saved = Saved();
      await tester.pumpWidget(harness(body, voices(body, ['a', 'b']), saved));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      final from = tester.getCenter(chip('a'));
      final gesture = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      expect(lifted, findsOneWidget);
      await gesture.moveTo(Offset(from.dx, lineTop(tester, 4) + 4));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(
        saved.text.trimRight(),
        'Plan\nFirst words\nSecond words\n[a]\n[b]',
      );
      await tester.pump(const Duration(milliseconds: 600));

      await undoKeys(tester);
      expect(
        saved.text.trimRight(),
        'Plan\n[a]\nFirst words\nSecond words\n[b]',
      );
      await undoKeys(tester, redo: true);
      expect(
        saved.text.trimRight(),
        'Plan\nFirst words\nSecond words\n[a]\n[b]',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('with the caret in the note, Undo takes the move back as '
        'the step before it', (tester) async {
      final saved = Saved();
      await tester.pumpWidget(harness(body, voices(body, ['a', 'b']), saved));
      await tester.pump();
      await tester.tapAt(
        tester.getTopLeft(find.byType(NoteField)) + const Offset(4, 4),
      );
      await tester.pump(const Duration(milliseconds: 600));
      tester.state<NoteFieldState>(noteField).takeTyping('My ');
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        saved.text.trimRight(),
        'My Plan\n[a]\nFirst words\nSecond words\n[b]',
      );

      final from = tester.getCenter(chip('b'));
      final gesture = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      await gesture.moveTo(Offset(from.dx, lineTop(tester, 1) + 4));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        saved.text.trimRight(),
        'My Plan\n[b]\n[a]\nFirst words\nSecond words',
      );

      await undoKeys(tester);
      expect(
        saved.text.trimRight(),
        'My Plan\n[a]\nFirst words\nSecond words\n[b]',
      );
      await undoKeys(tester);
      expect(
        saved.text.trimRight(),
        'Plan\n[a]\nFirst words\nSecond words\n[b]',
      );
      await undoKeys(tester, redo: true);
      await undoKeys(tester, redo: true);
      expect(
        saved.text.trimRight(),
        'My Plan\n[b]\n[a]\nFirst words\nSecond words',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('two cards that traded places trade back on Undo', (
      tester,
    ) async {
      const pair = 'Plan\n$anchor\n$anchor\nWords\n';
      final saved = Saved();
      await tester.pumpWidget(harness(pair, voices(pair, ['a', 'b']), saved));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      final from = tester.getCenter(chip('a'));
      final gesture = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      await gesture.moveTo(Offset(from.dx, lineTop(tester, 3) + 4));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(saved.text.trimRight(), 'Plan\n[b]\n[a]\nWords');

      await undoKeys(tester);
      expect(saved.text.trimRight(), 'Plan\n[a]\n[b]\nWords');
      await undoKeys(tester, redo: true);
      expect(saved.text.trimRight(), 'Plan\n[b]\n[a]\nWords');
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });
}
