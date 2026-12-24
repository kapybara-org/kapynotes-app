import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/images/image_clipboard.dart';
import 'package:kapy_notes/paste/clipboard_snapshot.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:material_ui/material_ui.dart';

import 'support/note_driver.dart';
import 'test_fonts.dart';

const _table = '| Item | Cost |\n| --- | --- |\n| Coffee | 120 |\n| Tea | 80 |';

/// A table copied as plain text, as a markdown app or an AI's copy button
/// gives it.
class _Clipboard extends ImageClipboard {
  const _Clipboard();

  @override
  Future<ClipboardSnapshot> readSnapshot() async =>
      const ClipboardSnapshot(text: _table);
}

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'paste-table-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

late CalcEngine _engine;

/// The editor on [body]. Opened to add to the end, as the app opens a note
/// it has been away from, the note gets an empty line under its last; still
/// open from writing it, it ends at its last line.
Future<GlobalKey<NoteEditorState>> _pumpEditor(
  WidgetTester tester,
  String body, {
  bool startAtEnd = false,
}) async {
  final editor = GlobalKey<NoteEditorState>();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: NoteEditor(
          key: editor,
          noteId: 'paste-table',
          initialBody: body,
          markdownEnabled: true,
          clipboard: const _Clipboard(),
          autofocus: true,
          startAtEnd: startAtEnd,
          now: () => DateTime(2026, 12, 23, 12),
          engine: _engine,
          highlighter: Highlighter(_engine.registry),
          resultsVisible: true,
          writingFont: WritingFont.mixed,
          shortcuts: ShortcutPrefs(_MemoryStore())..load(),
          onDocumentChanged: (_, _, _, _) {},
          onSettingsPressed: () {},
        ),
      ),
    ),
  );
  await tester.pump();
  return editor;
}

/// Pastes the way ⌘V or Ctrl+V does.
Future<void> _paste(
  WidgetTester tester,
  GlobalKey<NoteEditorState> editor,
) async {
  await editor.currentState!.handlePaste(SelectionChangedCause.keyboard);
  await tester.pump();
  await tester.pump();
}

/// What the note draws as tables, and how many tasks it counts.
void _expectOneTable(WidgetTester tester, {required int tasks}) {
  final note = NoteDriver(tester);
  final text = note.value.text;
  expect(taskLines(text), hasLength(tasks));
  final tables = note.controller.markdownFor(text).tables;
  expect(tables, hasLength(1));
  expect(tables.single.rows, hasLength(3));
  expect(text.substring(tables.single.start, tables.single.end), _table);
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
}

void _desktopTest(String description, WidgetTesterCallback body) =>
    testWidgets(description, (tester) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await body(tester);
    }, variant: TargetPlatformVariant.desktop());

void main() {
  setUpAll(() async {
    await loadTestFonts();
    _engine = CalcEngine();
  });

  /// Clicks well below the note's last line, in the empty page under it.
  Future<void> clickBelowTheNote(WidgetTester tester) async {
    final note = NoteDriver(tester);
    final last = note
        .caretRect(TextPosition(offset: note.value.text.length))
        .shift(note.toGlobal(Offset.zero));
    await tester.tapAt(Offset(last.center.dx + 40, last.bottom + 60));
    await tester.pump(const Duration(milliseconds: 500));
  }

  const body = 'Groceries\n- [ ] milk\n- [ ] eggs';

  _desktopTest('a table pasted after a click below the task just written is '
      'a table, and the tasks stay two', (tester) async {
    final editor = await _pumpEditor(tester, body);
    await clickBelowTheNote(tester);
    expect(
      NoteDriver(tester).value.selection,
      const TextSelection.collapsed(offset: body.length),
    );

    await _paste(tester, editor);
    expect(NoteDriver(tester).value.text, '$body\n$_table');
    _expectOneTable(tester, tasks: 2);
    await _finish(tester);
  });

  _desktopTest('a table pasted after a click below the last task of a note '
      'opened to add to is a table, and the tasks stay two', (tester) async {
    final editor = await _pumpEditor(tester, body, startAtEnd: true);
    await clickBelowTheNote(tester);
    expect(NoteDriver(tester).value.text, '$body\n\n');

    await _paste(tester, editor);
    expect(NoteDriver(tester).value.text, '$body\n\n$_table');
    _expectOneTable(tester, tasks: 2);
    await _finish(tester);
  });

  _desktopTest('a table pasted on the empty task Return leaves is a table in '
      'its place', (tester) async {
    final editor = await _pumpEditor(tester, body);
    NoteDriver(tester).controller.selection = const TextSelection.collapsed(
      offset: body.length,
    );
    await tester.pump();
    await tester.enterNote('$body\n');
    await tester.pumpAndSettle();
    expect(NoteDriver(tester).value.text, '$body\n- [ ] ');

    await _paste(tester, editor);
    expect(NoteDriver(tester).value.text, '$body\n$_table');
    _expectOneTable(tester, tasks: 2);
    await _finish(tester);
  });

  _desktopTest('a table pasted in a blank note is a table', (tester) async {
    final editor = await _pumpEditor(tester, '');
    await _paste(tester, editor);
    expect(NoteDriver(tester).value.text, _table);
    _expectOneTable(tester, tasks: 0);
    await _finish(tester);
  });
}
