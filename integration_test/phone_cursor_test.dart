// Probe: how Gboard on an Android emulator moves the caret in the note.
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

void main() {
  offlineBinding();

  Future<void> say(String what) => deviceAction('warn:probe: $what');

  testWidgets('probe', (tester) async {
    final engine = CalcEngine();
    final body = [
      '# Trip',
      for (var i = 0; i < 150; i++) 'Line $i has some words to walk through',
    ].join('\n');
    final caret = body.indexOf('Line 75 ') + 5;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: NoteEditor(
            noteId: 'probe',
            initialBody: body,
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
    for (var i = 0; i < 300 && tester.view.viewInsets.bottom == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 2));
    await deviceAction('ime');
    final controller = tester
        .widget<NoteField>(find.byType(NoteField))
        .controller;
    final size = tester.view.physicalSize;
    final inset = tester.view.viewInsets.bottom;
    final pad = tester.view.viewPadding.bottom;
    await say(
      'size $size dpr ${tester.view.devicePixelRatio} inset $inset pad $pad selection ${controller.selection}',
    );
    await deviceShot('cursor-probe-keyboard');

    final events = <String>[];
    bool onKey(KeyEvent event) {
      events.add(
        'key ${event.runtimeType} ${event.logicalKey.keyLabel} ${event.physicalKey.debugName}',
      );
      return false;
    }

    HardwareKeyboard.instance.addHandler(onKey);
    var last = controller.value;
    void onChange() {
      final now = controller.value;
      if (now.selection != last.selection || now.text != last.text) {
        events.add(
          'sel ${now.selection.baseOffset}-${now.selection.extentOffset} len ${now.text.length}',
        );
      }
      last = now;
    }

    controller.addListener(onChange);

    final w = size.width;
    final keysBottom = size.height - pad;
    final area = inset - pad;
    final row = area / 5;
    Future<void> swipe(
      String name,
      double x1,
      double y1,
      double x2,
      double y2,
      int ms,
    ) async {
      events.clear();
      final before = controller.selection;
      final error = await deviceAction(
        'swipe:${x1.round()},${y1.round()},${x2.round()},${y2.round()},$ms',
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await say(
        '$name (${error ?? 'ok'}): ${before.baseOffset}-${before.extentOffset} -> ${controller.selection.baseOffset}-${controller.selection.extentOffset}, len ${controller.text.length}, ${events.length} events: ${events.take(12).join(' | ')} ... ${events.length > 12 ? events.skip(events.length - 4).join(' | ') : ''}',
      );
    }

    final spaceY = keysBottom - row / 2;
    await swipe('space right', w * .42, spaceY, w * .66, spaceY, 900);
    await swipe('space left', w * .62, spaceY, w * .32, spaceY, 900);
    await swipe('space right long', w * .3, spaceY, w * .74, spaceY, 2500);
    await swipe('space up', w * .5, spaceY, w * .5, spaceY - row * 2, 900);
    await deviceShot('cursor-probe-after-space');
    final deleteY = keysBottom - row * 1.5;
    await swipe('delete left', w * .93, deleteY, w * .55, deleteY, 1200);
    await deviceShot('cursor-probe-after-delete');

    for (final key in [
      'KEYCODE_DPAD_RIGHT',
      'KEYCODE_DPAD_DOWN',
      'KEYCODE_DPAD_LEFT',
    ]) {
      events.clear();
      final before = controller.selection;
      final error = await deviceAction('key:$key');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await say(
        '$key (${error ?? 'ok'}): ${before.baseOffset} -> ${controller.selection.baseOffset}: ${events.join(' | ')}',
      );
    }
    HardwareKeyboard.instance.removeHandler(onKey);
    controller.removeListener(onChange);
  });
}
