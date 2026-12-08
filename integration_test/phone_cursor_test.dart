// Moving the caret from the keyboard on a real phone, as in other editors:
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_cursor_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// On an iPhone the space bar held turns the keyboard into a trackpad, and the
// engine sends its moves as TextInputClient.updateFloatingCursor. A test
// can't hold the simulator's space bar, so it sends what the engine sends,
// through the text input channel, into the app on the phone. The shots show
// the floating caret, the grey caret at its place, and the keyboard.
//
// On Android the run's host swipes Gboard's own space bar and delete key on
// the emulator, and presses arrow keys of a keyboard plugged into it, where
// tool/ci/phone_screenshots.sh names the device. Its shots show Gboard's
// strip of suggestions over the note.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/kapy_cursor_peek.dart';
import 'package:material_ui/material_ui.dart';

import 'offline_binding.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-cursor-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

final _body = [
  '# Trip to Goa',
  for (var i = 1; i <= 120; i++) 'Line $i has a few words to walk through',
].join('\n');

void main() {
  offlineBinding();

  /// The editor over [_body] with the caret at [caret] and the keyboard up
  /// and still.
  Future<NoteFieldState> open(
    WidgetTester tester,
    int caret, {
    bool dark = true,
  }) async {
    final engine = CalcEngine();
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: Scaffold(
          body: NoteEditor(
            noteId: 'phone-cursor',
            initialBody: _body,
            engine: engine,
            highlighter: Highlighter(engine.registry),
            resultsVisible: true,
            markdownEnabled: true,
            autofocus: true,
            startAtEnd: true,
            initialCaret: caret,
            ensureKeyboardVisible: true,
            onDocumentChanged: (_, _, _, _) {},
            onSettingsPressed: () {},
            shortcuts: ShortcutPrefs(_MemoryStore())..load(),
            writingFont: WritingFont.handwritten,
          ),
        ),
      ),
    );
    var inset = 0.0;
    for (var i = 0, still = 0; i < 300 && still < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final now = tester.view.viewInsets.bottom;
      still = now > 0 && now == inset ? still + 1 : 0;
      inset = now;
    }
    expect(inset, greaterThan(0), reason: 'the keyboard never came up');
    final field = tester.state<NoteFieldState>(find.byType(NoteField));
    expect(field.widget.controller.selection.baseOffset, caret);
    return field;
  }

  /// Sends what the iOS engine sends for the keyboard's trackpad. A debug
  /// build takes -1 as the client it's for, whichever that is.
  Future<void> float(
    WidgetTester tester,
    String state, [
    Offset at = Offset.zero,
  ]) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      SystemChannels.textInput.codec.encodeMethodCall(
        MethodCall('TextInputClient.updateFloatingCursor', [
          -1,
          'FloatingCursorDragState.$state',
          {'X': at.dx, 'Y': at.dy},
        ]),
      ),
      (_) {},
    );
    await tester.pump();
  }

  int lineOf(int offset) => '\n'.allMatches(_body.substring(0, offset)).length;

  testWidgets('the held space bar walks the caret across lines, scrolls the '
      'note at its foot, and lands where it is let go', (tester) async {
    if (!Platform.isIOS) {
      markTestSkipped('Only iOS sends a floating cursor.');
      return;
    }
    final start = _body.indexOf('Line 3 ');
    final field = await open(tester, start);
    final controller = field.widget.controller;
    final scroll = field.widget.scrollController;
    final row = field.layout.rowHeight;

    await float(tester, 'start');
    await float(tester, 'update', Offset(40, row));
    await float(tester, 'update', Offset(90, row * 2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(field.floatingCaret, isNotNull);
    expect(controller.selection.baseOffset, start);
    // Only the floating caret: Kapy never peeks from the caret left behind.
    expect(find.byKey(KapyCursorPeek.overlayKey), findsNothing);
    await screenshot('cursor-floating-dark', device: true);

    // Down past the last row in view, as far as the engine lets it go.
    final opened = scroll.offset;
    await float(tester, 'update', Offset(90, field.box!.size.height));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(scroll.offset, greaterThan(opened + row * 3));
    await float(tester, 'end');
    await tester.pumpAndSettle();
    expect(field.floatingCaret, isNull);
    expect(controller.text, _body);
    final landed = controller.selection;
    expect(landed.isCollapsed, isTrue);
    expect(lineOf(landed.baseOffset), greaterThan(lineOf(start) + 6));
    final caret = field.caretRectAt(landed.extent)!;
    expect(caret.top, greaterThanOrEqualTo(0));
    expect(caret.bottom, lessThanOrEqualTo(field.box!.size.height));
    await screenshot('cursor-floating-landed-dark', device: true);
  });

  testWidgets('the floating caret on a light note', (tester) async {
    if (!Platform.isIOS) {
      markTestSkipped('Only iOS sends a floating cursor.');
      return;
    }
    final start = _body.indexOf('Line 3 ');
    final field = await open(tester, start, dark: false);
    final row = field.layout.rowHeight;
    await float(tester, 'start');
    await float(tester, 'update', Offset(90, row * 2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(field.floatingCaret, isNotNull);
    expect(find.byKey(KapyCursorPeek.overlayKey), findsNothing);
    await screenshot('cursor-floating-light', device: true);
    await float(tester, 'end');
    await tester.pumpAndSettle();
    expect(field.widget.controller.selection.baseOffset, isNot(start));
  });

  testWidgets('Gboard\'s space-bar swipe moves the caret through the note, '
      'a keyboard\'s arrow keys do too, and the swipe from delete takes a '
      'word at a time', (tester) async {
    if (!Platform.isAndroid || !hostReadsScreens) {
      markTestSkipped(
        'Needs Gboard on an emulator under phone_screenshots.sh.',
      );
      return;
    }
    final start = _body.indexOf('Line 60 ') + 10;
    final field = await open(tester, start);
    final controller = field.widget.controller;

    // Gboard's space bar is the middle of its bottom row, above the
    // navigation bar: its keys and the strip over them are five rows.
    final view = tester.view;
    final keysBottom = view.physicalSize.height - view.viewPadding.bottom;
    final row = (view.viewInsets.bottom - view.viewPadding.bottom) / 5;
    final y = (keysBottom - row / 2).round();
    final width = view.physicalSize.width;
    Future<void> swipe(double from, double to) async {
      final x1 = (width * from).round();
      final x2 = (width * to).round();
      expect(await deviceAction('swipe:$x1,$y,$x2,$y,900'), isNull);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await swipe(0.42, 0.68);
    final right = controller.selection.baseOffset;
    expect(right, greaterThan(start + 2));
    expect(controller.text, _body);
    await deviceShot('cursor-space-swipe-android');
    await swipe(0.62, 0.30);
    expect(controller.selection.baseOffset, lessThan(right - 2));
    expect(controller.text, _body);

    Future<int> key(String code) async {
      final before = controller.selection.baseOffset;
      expect(await deviceAction('key:$code'), isNull);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return controller.selection.baseOffset - before;
    }

    expect(await key('KEYCODE_DPAD_RIGHT'), 1);
    expect(await key('KEYCODE_DPAD_LEFT'), -1);
    final line = lineOf(controller.selection.baseOffset);
    await key('KEYCODE_DPAD_DOWN');
    expect(lineOf(controller.selection.baseOffset), line + 1);
    expect(controller.text, _body);

    // From the end of a line, a swipe left from delete selects back a word
    // at a time, and letting go deletes just those words.
    final end = _body.indexOf('\nLine 61 ');
    controller.selection = TextSelection.collapsed(offset: end);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final deleteY = (keysBottom - row * 1.5).round();
    final x1 = (width * .93).round();
    final x2 = (width * .53).round();
    expect(await deviceAction('swipe:$x1,$deleteY,$x2,$deleteY,1500'), isNull);
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final at = controller.selection.baseOffset;
    final removed = _body.substring(at, end);
    expect(controller.text, _body.replaceRange(at, end, ''));
    expect(removed.length, inInclusiveRange(1, 30), reason: removed);
    expect(removed, isNot(contains('\n')));
    expect(_body[at - 1], ' ', reason: 'whole words: $removed');
    await deviceShot('cursor-delete-swipe-android');
  });
}
