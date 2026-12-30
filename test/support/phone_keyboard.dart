// A phone's note editor with its keyboard up, and the platform's side of
// Android's input connection, for tests of typing and moving the caret from
// a phone's keyboard.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/phone_keyboard.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/kapy_peek_day.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:material_ui/material_ui.dart';

import 'note_driver.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-keyboard-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _phone = Size(390, 844);
const _keyboard = 300.0;

final iOS = TargetPlatformVariant.only(TargetPlatform.iOS);
final android = TargetPlatformVariant.only(TargetPlatform.android);

String noteLines(int count) =>
    [for (var i = 1; i <= count; i++) 'Line $i of the note'].join('\n');

/// The editor as a phone shows it, with the keyboard up and the caret at
/// [caret], in a hidden note's while [keyboardLearns] says not. Two fingers
/// change [textScale], when it is given.
Future<NoteDriver> openOnPhone(
  WidgetTester tester,
  String body,
  int caret, {
  ValueListenable<bool>? keyboardLearns,
  int Function()? kapyPeekToday,
  bool readOnly = false,
  ValueNotifier<double>? textScale,
  Widget Function(Widget editor)? around,
}) async {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final engine = CalcEngine();
  final learns = keyboardLearns ?? ValueNotifier(true);
  final scale = textScale ?? ValueNotifier(1.0);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      actions: {
        ...WidgetsApp.defaultActions,
        EditableTextTapOutsideIntent: TouchUnfocusAction(),
      },
      home: Scaffold(
        body: ListenableBuilder(
          listenable: Listenable.merge([learns, scale]),
          builder: (context, _) => (around ?? (editor) => editor)(
            NoteEditor(
              noteId: 'phone-keyboard',
              keyboardLearns: learns.value,
              editorTextScale: scale.value,
              onEditorTextScaleChanged: textScale == null
                  ? null
                  : (value) => textScale.value = value,
              cursorPeekDay: kapyPeekToday == null
                  ? null
                  : KapyPeekDay.cursor(_MemoryStore(), today: kapyPeekToday),
              initialBody: body,
              readOnly: readOnly,
              engine: engine,
              highlighter: Highlighter(engine.registry),
              resultsVisible: true,
              markdownEnabled: true,
              onDocumentChanged: (_, _, _, _) {},
              onSettingsPressed: () {},
              shortcuts: ShortcutPrefs(_MemoryStore())..load(),
              writingFont: WritingFont.handwritten,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final driver = NoteDriver(tester);
  if (readOnly) return driver;
  await tester.showNoteKeyboard();
  tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
  await tester.pumpAndSettle();
  driver.state.userUpdateTextEditingValue(
    driver.value.copyWith(selection: TextSelection.collapsed(offset: caret)),
    SelectionChangedCause.tap,
  );
  await tester.pumpAndSettle();
  expect(driver.value.selection, TextSelection.collapsed(offset: caret));
  return driver;
}

/// The platform's side of the input connection, as Android's keeps it: the
/// window it was last sent, with its own edits since made in it.
class PhonePlatform {
  PhonePlatform(this.tester);

  final WidgetTester tester;
  TextEditingValue _value = TextEditingValue.empty;
  int _read = 0;

  /// What the platform holds now.
  TextEditingValue get value {
    final log = tester.testTextInput.log;
    for (; _read < log.length; _read++) {
      if (log[_read].method == 'TextInput.setEditingState') {
        _value = TextEditingValue.fromJSON(
          (log[_read].arguments as Map).cast<String, dynamic>(),
        );
      }
    }
    return _value;
  }

  /// Where the window the platform holds starts in the note.
  int get windowStart =>
      NoteDriver(tester).value.selection.extentOffset -
      value.selection.extentOffset;

  /// Moves the selection's extent [by] characters, as Gboard's swipes do
  /// through the input connection, and with [extend] keeps its base.
  Future<void> select(int by, {bool extend = false}) {
    final old = value.selection;
    final extent = old.extentOffset + by;
    return _send(
      selection: TextSelection(
        baseOffset: extend ? old.baseOffset : extent,
        extentOffset: extent,
      ),
    );
  }

  /// Deletes the selection, as Gboard does when its swipe from delete is
  /// let go.
  Future<void> deleteSelection() {
    final selection = value.selection;
    return _send(replace: selection, text: '');
  }

  /// Shows [word] as what is being composed, in place of what was, or at
  /// the caret: a key typed with suggestions on, a glide-typed word, or a
  /// suggestion picked before it's committed.
  Future<void> compose(String word) {
    final range = _composingOrSelection;
    return _send(
      replace: range,
      text: word,
      composing: TextRange(start: range.start, end: range.start + word.length),
    );
  }

  /// Commits [text] in place of what is being composed, or at the caret, as
  /// a suggestion or an emoji picked from the strip, or a space typed.
  Future<void> commit(String text) =>
      _send(replace: _composingOrSelection, text: text);

  /// Ends the composing, keeping what was composed, as a keyboard does
  /// before the next word, Return or the caret moving.
  Future<void> finish() => _send(selection: value.selection);

  TextRange get _composingOrSelection {
    final value = this.value;
    return value.composing.isValid && !value.composing.isCollapsed
        ? value.composing
        : value.selection;
  }

  Future<void> _send({
    TextRange? replace,
    String text = '',
    TextSelection? selection,
    TextRange composing = TextRange.empty,
  }) async {
    final old = value;
    final caret = replace == null ? null : replace.start + text.length;
    final made = selection ?? TextSelection.collapsed(offset: caret!);
    final delta = <String, dynamic>{
      'oldText': old.text,
      'deltaText': text,
      'deltaStart': replace?.start ?? -1,
      'deltaEnd': replace?.end ?? -1,
      'selectionBase': made.baseOffset,
      'selectionExtent': made.extentOffset,
      'selectionAffinity': made.affinity.toString(),
      'selectionIsDirectional': made.isDirectional,
      'composingBase': composing.isValid ? composing.start : -1,
      'composingExtent': composing.isValid ? composing.end : -1,
    };
    _value = TextEditingDelta.fromJSON(delta).apply(old);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      SystemChannels.textInput.codec.encodeMethodCall(
        MethodCall('TextInputClient.updateEditingStateWithDeltas', [
          -1,
          {
            'deltas': [delta],
          },
        ]),
      ),
      (_) {},
    );
    await tester.pump();
  }
}
