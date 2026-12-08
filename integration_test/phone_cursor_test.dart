// Probe 2: Gboard's delete swipe in the note, and in stock fields with and
// without suggestions.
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

final _body = [
  '# Trip',
  for (var i = 0; i < 150; i++) 'Line $i has some words to walk through',
].join('\n');
final _caret = _body.indexOf('Line 75 ') + 20;

void main() {
  offlineBinding();

  Future<void> say(String what) => deviceAction('warn:probe: $what');

  Future<TextEditingController> mount(WidgetTester tester, String kind) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final engine = CalcEngine();
    final stock = TextEditingController(text: _body)
      ..selection = TextSelection.collapsed(offset: _caret);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: switch (kind) {
            'note' => NoteEditor(
              key: UniqueKey(),
              noteId: 'probe',
              initialBody: _body,
              engine: engine,
              highlighter: Highlighter(engine.registry),
              resultsVisible: true,
              markdownEnabled: true,
              autofocus: true,
              startAtEnd: true,
              initialCaret: _caret,
              ensureKeyboardVisible: true,
              onDocumentChanged: (_, _, _, _) {},
              onSettingsPressed: () {},
              shortcuts: ShortcutPrefs(_MemoryStore())..load(),
              writingFont: WritingFont.handwritten,
            ),
            _ => TextField(
              key: UniqueKey(),
              controller: stock,
              autofocus: true,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              autocorrect: false,
              enableSuggestions: kind == 'suggesting',
            ),
          },
        ),
      ),
    );
    for (var i = 0; i < 300 && tester.view.viewInsets.bottom == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 2));
    return kind == 'note'
        ? tester.widget<NoteField>(find.byType(NoteField)).controller
        : stock;
  }

  for (final kind in ['note', 'quiet', 'suggesting']) {
    for (final reach in [0.10, 0.25, 0.40]) {
      testWidgets('probe $kind $reach', (tester) async {
        final controller = await mount(tester, kind);
        final size = tester.view.physicalSize;
        final inset = tester.view.viewInsets.bottom;
        final pad = tester.view.viewPadding.bottom;
        final events = <String>[];
        var last = controller.value;
        void onChange() {
          final now = controller.value;
          if (now.selection != last.selection || now.text != last.text) {
            events.add(
              '${now.selection.baseOffset}-${now.selection.extentOffset}/${now.text.length}',
            );
          }
          last = now;
        }

        controller.addListener(onChange);
        final w = size.width;
        final keysBottom = size.height - pad;
        final row = (inset - pad) / 5;
        final y = keysBottom - row * 1.5;
        final before = controller.selection;
        final error = await deviceAction(
          'swipe:${(w * .93).round()},${y.round()},${(w * (.93 - reach)).round()},${y.round()},1500',
        );
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        if (reach == 0.25) await deviceShot('cursor-probe-$kind');
        await say(
          '$kind delete reach $reach (${error ?? 'ok'}): ${before.baseOffset} -> ${controller.selection.baseOffset}, len ${_body.length} -> ${controller.text.length}; ${events.length} events: ${events.take(20).join(' ')}',
        );
        controller.removeListener(onChange);
      });
    }
  }
}
