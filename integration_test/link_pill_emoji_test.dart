// Sanjay's line from KAP-906 in the note editor, on the Mac and on a real
// phone or simulator, so a reviewer sees link pills beside emoji drawn in
// the system's own emoji font, which no Linux run has.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/link_pill_emoji_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// A plain address leaves an emoji written straight after it out of its pill,
// an emoji inside one stays in it, and an emoji against a pill keeps a bare
// gap from it, as a bracket keeps its own. A pill that wraps keeps its
// start and icon on the row its address starts, inside the margins
// (KAP-907). Each theme is a screenshot in build/screenshots.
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
  _MemoryStore() : super(fileName: 'link-pill-emoji-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _body =
    'Links\n'
    'Emoji tight \u{1F389}https://example.com\u{1F389} and '
    '<https://example.com>\u{1F525} done\n'
    'Inside https://example.com/\u{1F389}/x stays\n'
    'See (https://example.com) and x (https://example.com) y\n'
    // Wrapped at a phone's width (KAP-907): bare at a line's start, and long.
    'example.com on a line of its own\n'
    'A long one https://example.com/a/very/long/path/that/wraps/on/a/phone end';

void main() {
  offlineBinding();

  for (final light in [false, true]) {
    final theme = light ? 'light' : 'dark';
    testWidgets('link pills beside emoji, $theme', (tester) async {
      final engine = CalcEngine();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: light ? KapyTheme.light() : KapyTheme.dark(),
          home: Scaffold(
            body: NoteEditor(
              noteId: 'link-pill-emoji',
              initialBody: _body,
              engine: engine,
              highlighter: Highlighter(engine.registry),
              resultsVisible: true,
              markdownEnabled: true,
              onDocumentChanged: (_, _, _, _) {},
              onSettingsPressed: () {},
              shortcuts: ShortcutPrefs(_MemoryStore())..load(),
              writingFont: WritingFont.clean,
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final controller = tester
          .widget<NoteField>(find.byType(NoteField))
          .controller;
      final plain = _body.indexOf('https://');
      final inside = _body.indexOf('https://', _body.indexOf('Inside'));
      expect(
        controller.linkChips(_body).map((chip) => (chip.start, chip.end)),
        containsAll([
          (plain, _body.indexOf('\u{1F389}', plain)),
          (inside, _body.indexOf(' stays')),
        ]),
      );
      await screenshot('link-pill-emoji-$theme');
    });
  }
}
