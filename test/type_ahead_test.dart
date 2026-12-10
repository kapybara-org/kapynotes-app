import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/type_ahead.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'type-ahead-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

const _list = 'Groceries milk eggs';

/// KAP-388: keys typed right after a shortcut that opens a field go into that
/// field, however long the frame that builds it takes, and never into the
/// text the keyboard was in before.
///
/// Nothing pumps between the shortcut and the typing, as on a slow frame:
/// each key reaches the app, and one the app leaves alone goes on to the
/// field holding the keyboard as typing, the way the platform passes it on.
void main() {
  late _Store store;
  late NotesStore notes;
  late TaskLibrary tasks;
  late LayoutPrefs prefs;
  late ShortcutPrefs shortcuts;
  late String listId;

  setUpAll(loadTestFonts);

  final variant = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.macOS,
  });

  void testOnBothMacAndLinux(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) => testWidgets(description, body, variant: variant);

  setUp(() {
    store = _Store();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    notes = NotesStore(store, now: () => DateTime(2026, 11, 26, 9, 30));
    tasks = TaskLibrary(
      notes: notes,
      store: store,
      state: SyncState(store),
      storage: MemoryDocStorage(),
    );
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('kapynotes/window_material'),
          (call) async => false,
        );
  });

  Future<void> pump(
    WidgetTester tester, {
    VoiceRecordingController? recording,
    FakeKapyAi? kapyAi,
  }) async {
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1500, 800);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await notes.load();
      listId = notes.create(body: _list).id;
      await tasks.load();
      await tasks.reconcileNow();
    });
    prefs.load();
    prefs.lastOpenedNoteId = listId;
    shortcuts.load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: shortcuts,
        tasks: tasks,
        recording: recording,
        kapyAi: kapyAi,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> chord(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(modifier);
  }

  Future<void> press(WidgetTester tester, ShortcutAction action) async {
    final binding = shortcuts.bindingFor(action)!;
    final onMac = defaultTargetPlatform == TargetPlatform.macOS;
    expect(binding.meta, onMac);
    expect(binding.control, !onMac);
    expect(binding.alt, isFalse);
    await chord(tester, binding.logicalKey, shift: binding.shift);
  }

  /// Presses [action]'s keys, whichever modifiers it takes.
  Future<void> pressAny(WidgetTester tester, ShortcutAction action) async {
    final binding = shortcuts.bindingFor(action)!;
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

  /// Types [text] with no frame in between. A new line in it is ⇧↵.
  Future<void> type(WidgetTester tester, String text) async {
    for (final character in text.split('')) {
      final newLine = character == '\n';
      if (newLine) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final handled = await tester.sendKeyEvent(
        newLine
            ? LogicalKeyboardKey.enter
            : character == ' '
            ? LogicalKeyboardKey.space
            : LogicalKeyboardKey(character.toLowerCase().codeUnitAt(0)),
        character: newLine ? null : character,
      );
      if (newLine) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      final input = tester.testTextInput;
      final state = input.editingState;
      if (handled || state == null) continue;
      final value = TextEditingValue.fromJSON(state);
      final selection = value.selection.isValid
          ? value.selection
          : TextSelection.collapsed(offset: value.text.length);
      // What typing leaves: the character in place of the selection, and
      // the caret after it.
      final typed = TextEditingValue(
        text: value.text.replaceRange(
          selection.start,
          selection.end,
          character,
        ),
        selection: TextSelection.collapsed(
          offset: selection.start + character.length,
        ),
      );
      input.editingState = typed.toJSON();
      input.updateEditingValue(typed);
      await tester.idle();
    }
  }

  /// Into the list's text with all of it selected.
  Future<void> selectAllOfTheList(WidgetTester tester) async {
    tester.state<NoteEditorState>(find.byType(NoteEditor).first).focusAtEnd();
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'note-editor:$listId',
    );
    await chord(tester, LogicalKeyboardKey.keyA);
    await tester.pumpAndSettle();
  }

  String focusedText(WidgetTester tester) => tester
      .widgetList<EditableText>(find.byType(EditableText))
      .firstWhere((field) => field.focusNode.hasPrimaryFocus)
      .controller
      .text;

  testOnBothMacAndLinux('what is typed right after a new note goes into it', (
    tester,
  ) async {
    await pump(tester);
    await selectAllOfTheList(tester);

    await press(tester, ShortcutAction.newNote);
    await type(tester, 'zz');
    await tester.pumpAndSettle();

    expect(notes.byId(listId)!.body, _list);
    final made = notes.notes.firstWhere((note) => note.id != listId);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'note-editor:${made.id}',
    );
    expect(notes.byId(made.id)!.body, startsWith('zz'));
  });

  testOnBothMacAndLinux(
    'what is typed right after the menu opens goes into its field',
    (tester) async {
      await pump(tester);
      await selectAllOfTheList(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      await press(tester, ShortcutAction.findNotes);
      await type(tester, 'milk');
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('command-menu')), findsOneWidget);
      expect(focusedText(tester), 'milk');
      expect(notes.byId(listId)!.body, _list);
    },
  );

  testOnBothMacAndLinux(
    "what is typed right after find's own chord opens goes into its field",
    (tester) async {
      await pump(tester);
      await selectAllOfTheList(tester);

      await press(tester, ShortcutAction.findInNote);
      await type(tester, 'milk');
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('note-find-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('command-menu')), findsNothing);
      expect(focusedText(tester), 'milk');
      expect(notes.byId(listId)!.body, _list);
    },
  );

  testOnBothMacAndLinux(
    'what is typed right after Link goes into its address',
    (tester) async {
      await pump(tester);
      await selectAllOfTheList(tester);

      await press(tester, ShortcutAction.formatLink);
      await type(tester, 'kapy');
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Link address');
      expect(focusedText(tester), 'kapy');
      expect(notes.byId(listId)!.body, _list);
    },
  );

  testOnBothMacAndLinux('what is typed right after a new task goes into it', (
    tester,
  ) async {
    await pump(tester);
    await selectAllOfTheList(tester);

    await press(tester, ShortcutAction.newTask);
    await type(tester, 'call');
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');
    expect(focusedText(tester), 'call');
    expect(notes.byId(listId)!.body, _list);
  });

  testOnBothMacAndLinux(
    'what is typed after a new note takes its kept keys carries '
    'on after them',
    (tester) async {
      await pump(tester);
      await selectAllOfTheList(tester);

      await press(tester, ShortcutAction.newNote);
      await type(tester, 'zz');
      await tester.pumpAndSettle();
      await type(tester, 'y');
      await tester.pumpAndSettle();

      final made = notes.notes.firstWhere((note) => note.id != listId);
      expect(notes.byId(made.id)!.body, startsWith('zzy'));
    },
  );

  /// The note New note just made, as its body reads.
  String madeBody() => notes.notes.firstWhere((note) => note.id != listId).body;

  /// Types [text] a key a frame, as a person does on a quick machine.
  Future<void> typeFramed(WidgetTester tester, String text) async {
    for (final character in text.split('')) {
      await type(tester, character);
      await tester.pump();
    }
  }

  for (final (name, open) in <(String, Future<void> Function(WidgetTester))>[
    ('New note', (tester) => press(tester, ShortcutAction.newNote)),
    (
      '+ on the tab row',
      (tester) => tester.tap(find.byKey(const ValueKey('note-tabs-new'))),
    ),
    (
      'New note in a new tab',
      (tester) => press(tester, ShortcutAction.newNoteInNewTab),
    ),
  ]) {
    testOnBothMacAndLinux(
      'what is typed right after $name names the note it makes (KAP-737)',
      (tester) async {
        await pump(tester);
        await selectAllOfTheList(tester);

        await open(tester);
        await type(tester, 'Code test');
        await tester.pumpAndSettle();

        expect(notes.byId(listId)!.body, _list);
        expect(madeBody(), 'Code test\n');
      },
    );

    testOnBothMacAndLinux(
      'what is typed a key a frame after $name names the note it makes',
      (tester) async {
        await pump(tester);
        await selectAllOfTheList(tester);

        await open(tester);
        await typeFramed(tester, 'Code test');
        await tester.pumpAndSettle();

        expect(notes.byId(listId)!.body, _list);
        expect(madeBody(), 'Code test\n');
      },
    );
  }

  testOnBothMacAndLinux(
    '↵ typed right after New note ends the title and goes on below it',
    (tester) async {
      await pump(tester);
      await selectAllOfTheList(tester);

      await press(tester, ShortcutAction.newNote);
      await type(tester, 'Code');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await type(tester, 'test');
      await tester.pumpAndSettle();

      expect(notes.byId(listId)!.body, _list);
      expect(madeBody(), startsWith('Code\ntest'));
    },
  );

  for (final (pace, typing) in <(String, Future<void> Function(WidgetTester))>[
    ('at once', (tester) => type(tester, '/table')),
    ('a key a frame', (tester) => typeFramed(tester, '/table')),
  ]) {
    testOnBothMacAndLinux(
      'a / typed $pace after New note and ↵ starts a command, which esc '
      'takes back out (KAP-761)',
      (tester) async {
        await pump(tester);
        await selectAllOfTheList(tester);

        await press(tester, ShortcutAction.newNote);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await typing(tester);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('slash-command-menu')),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('slash-command-menu')), findsNothing);
        expect(madeBody(), '\n\n');
        expect(notes.byId(listId)!.body, _list);
      },
    );
  }

  for (final (pace, typing) in <(String, Future<void> Function(WidgetTester))>[
    (
      'at once',
      (tester) async {
        await type(tester, 'Table first');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await type(tester, '/table');
      },
    ),
    ('a key a frame', (tester) => typeFramed(tester, 'Table first\n/table')),
  ]) {
    testOnBothMacAndLinux(
      'what is typed $pace after New note starts the blank note open over '
      'names it, and nothing of the blank note is left (KAP-761)',
      (tester) async {
        await pump(tester);
        await selectAllOfTheList(tester);
        await press(tester, ShortcutAction.newNote);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await type(tester, '/table');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        final blank = notes.notes.firstWhere((note) => note.id != listId).id;

        await press(tester, ShortcutAction.newNote);
        await typing(tester);
        await tester.pumpAndSettle();

        expect(
          notes.notes.map((note) => note.id),
          unorderedEquals([listId, blank]),
        );
        expect(
          find.byKey(const ValueKey('slash-command-menu')),
          findsOneWidget,
        );
        expect(notes.byId(blank)!.body, 'Table first\n\n');
        expect(notes.byId(listId)!.body, _list);
      },
    );
  }

  testOnBothMacAndLinux(
    'what is typed right after Tasks opens from its key goes into its add '
    'row (KAP-761)',
    (tester) async {
      await pump(tester);
      await selectAllOfTheList(tester);

      await pressAny(tester, ShortcutAction.showTasks);
      await type(tester, 'call');
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');
      expect(focusedText(tester), 'call');
      expect(notes.byId(listId)!.body, _list);
    },
  );

  testOnBothMacAndLinux(
    'a question typed right after a new Kapy AI chat, its lines with ⇧↵, is '
    'asked whole and in order, and leaves the field empty (KAP-764)',
    (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final ai = FakeKapyAi();
      await pump(tester, kapyAi: ai);
      await selectAllOfTheList(tester);

      await press(tester, ShortcutAction.newKapyChat);
      await type(tester, 'first line\nsecond line\nthird line');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        [
          for (final call in ai.calls)
            if (call.startsWith('ask:')) call,
        ],
        [startsWith('ask:first line\nsecond line\nthird line:')],
      );
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'kapy-ai-composer',
      );
      expect(focusedText(tester), isEmpty);
      expect(notes.byId(listId)!.body, _list);
    },
  );

  testOnBothMacAndLinux(
    'what is typed while a recording is written out before New note makes '
    'its note goes into that note',
    (tester) async {
      final recording = _LateRecording();
      addTearDown(recording.dispose);
      await pump(tester, recording: recording);
      await selectAllOfTheList(tester);
      recording.noteId = listId;

      await press(tester, ShortcutAction.newNote);
      await typeFramed(tester, 'Code');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await type(tester, ' test');
      recording.finish.complete();
      await tester.pumpAndSettle();

      expect(notes.byId(listId)!.body, _list);
      expect(madeBody(), 'Code test\n');
    },
  );

  testOnBothMacAndLinux('↵ typed right after a new task adds it', (
    tester,
  ) async {
    await pump(tester);
    await selectAllOfTheList(tester);

    await press(tester, ShortcutAction.newTask);
    await type(tester, 'call');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add a task');
    expect(focusedText(tester), isEmpty);
    expect(find.text('call'), findsWidgets);
    expect(notes.byId(listId)!.body, _list);
    await tester.pump(const Duration(seconds: 10));
  });

  testOnBothMacAndLinux('esc typed right after the menu opens closes it', (
    tester,
  ) async {
    await pump(tester);
    await selectAllOfTheList(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    await press(tester, ShortcutAction.findNotes);
    await type(tester, 'mi');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('command-menu')), findsNothing);
    expect(notes.byId(listId)!.body, _list);
  });

  testOnBothMacAndLinux('esc typed right after Link closes the address', (
    tester,
  ) async {
    await pump(tester);
    await selectAllOfTheList(tester);

    await press(tester, ShortcutAction.formatLink);
    await type(tester, 'ka');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('Link address'),
    );
    expect(find.text('ka'), findsNothing);
    expect(notes.byId(listId)!.body, _list);
  });

  group('the hold itself', () {
    final first = TextEditingController();
    final second = TextEditingController();
    final firstFocus = FocusNode(debugLabel: 'first');
    final secondFocus = FocusNode(debugLabel: 'second');
    final plainFocus = FocusNode(debugLabel: 'takes no text');

    Future<void> fields(WidgetTester tester) async {
      first.value = const TextEditingValue(
        text: _list,
        selection: TextSelection(baseOffset: 0, extentOffset: _list.length),
      );
      second.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Column(
              children: [
                TextField(controller: first, focusNode: firstFocus),
                TextField(controller: second, focusNode: secondFocus),
                Focus(focusNode: plainFocus, child: const SizedBox(height: 8)),
              ],
            ),
          ),
        ),
      );
      firstFocus.requestFocus();
      await tester.pumpAndSettle();
    }

    /// What a shortcut that opens [secondFocus]'s field does.
    void open() {
      TypeAhead.hold();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => secondFocus.requestFocus(),
      );
    }

    Future<void> withControl(WidgetTester tester, LogicalKeyboardKey key) =>
        chord(tester, key);

    testOnBothMacAndLinux(
      'keeps letters, takes back what ⌫ erases, and pastes',
      (tester) async {
        await fields(tester);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.getData'
              ? <String, Object?>{'text': ' eggs'}
              : null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        open();
        await type(tester, 'milx');
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await type(tester, 'k');
        await withControl(tester, LogicalKeyboardKey.keyV);
        await type(tester, '.');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await withControl(tester, LogicalKeyboardKey.keyX);
        await withControl(tester, LogicalKeyboardKey.keyZ);
        await tester.pumpAndSettle();

        expect(first.text, _list);
        expect(secondFocus.hasPrimaryFocus, isTrue);
        expect(second.text, 'milk eggs.');
        expect(second.selection, const TextSelection.collapsed(offset: 10));
      },
    );

    testOnBothMacAndLinux(
      'leaves the caret after what it typed, as typing would',
      (tester) async {
        await fields(tester);
        TypeAhead.hold();
        await type(tester, 'oat');
        await tester.pumpAndSettle();

        expect(
          first.value,
          const TextEditingValue(
            text: 'oat',
            selection: TextSelection.collapsed(offset: 3),
          ),
        );
        await type(tester, 's');
        expect(first.text, 'oats');
      },
    );

    for (final (name, answer, reported) in [
      (
        'fails',
        () => throw PlatformException(code: 'busy'),
        isA<PlatformException>(),
      ),
      ('never answers', () => Completer<Object?>().future, isNull),
    ]) {
      testOnBothMacAndLinux(
        'a paste that $name still lets the rest of the keys go',
        (tester) async {
          await fields(tester);
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async =>
                call.method == 'Clipboard.getData' ? answer() : null,
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );

          open();
          await type(tester, 'a');
          await withControl(tester, LogicalKeyboardKey.keyV);
          await type(tester, 'b');
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();

          expect(second.text, 'ab');
          expect(tester.takeException(), reported);
          await type(tester, 'c');
          expect(second.text, 'abc');
        },
      );
    }

    testOnBothMacAndLinux('lets go once the field has the keyboard', (
      tester,
    ) async {
      await fields(tester);
      open();
      await tester.pumpAndSettle();

      await type(tester, 'go');
      await tester.pumpAndSettle();
      expect(second.text, 'go');
      expect(first.text, _list);
    });

    testOnBothMacAndLinux(
      'gives the keys back to the field that kept the keyboard',
      (tester) async {
        await fields(tester);
        TypeAhead.hold();
        await type(tester, 'oat');
        expect(first.text, _list);

        await tester.pumpAndSettle();
        expect(firstFocus.hasPrimaryFocus, isTrue);
        expect(first.text, 'oat');
      },
    );

    testOnBothMacAndLinux(
      'waits for the field it is told of, however many frames that takes',
      (tester) async {
        await fields(tester);
        TypeAhead.hold(ready: () => secondFocus.hasPrimaryFocus);
        await type(tester, 'oat');
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(first.text, _list);
        expect(second.text, isEmpty);

        secondFocus.requestFocus();
        await tester.pumpAndSettle();
        expect(first.text, _list);
        expect(second.text, 'oat');
      },
    );

    testOnBothMacAndLinux(
      'lets go into another text field that takes the keyboard meanwhile',
      (tester) async {
        await fields(tester);
        TypeAhead.hold(ready: () => false);
        await type(tester, 'oat');
        await tester.pump();
        expect(first.text, _list);

        secondFocus.requestFocus();
        await tester.pump();
        await tester.pump();
        expect(first.text, _list);
        expect(second.text, 'oat');
        await type(tester, 's');
        expect(second.text, 'oats');
      },
    );

    testOnBothMacAndLinux(
      'lets go at once into the field that has the keyboard when told the '
      'other will not come',
      (tester) async {
        await fields(tester);
        TypeAhead.hold(ready: () => false);
        await type(tester, 'oat');
        await tester.pump();
        expect(first.text, _list);

        TypeAhead.letGo();
        await tester.pump();
        expect(first.text, 'oat');
      },
    );

    testOnBothMacAndLinux(
      'once it has waited long enough, drops what it kept rather than type '
      'over the field it was typed in',
      (tester) async {
        await fields(tester);
        TypeAhead.hold(ready: () => false);
        await type(tester, 'oat');
        await tester.pump(
          TypeAhead.readyWait - const Duration(milliseconds: 1),
        );
        expect(first.text, _list);

        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(first.text, _list);
        await type(tester, 's');
        expect(first.text, 's');
      },
    );

    testOnBothMacAndLinux(
      'keeps waiting while the keyboard goes somewhere that takes no text',
      (tester) async {
        await fields(tester);
        TypeAhead.hold(ready: () => false);
        await type(tester, 'oat');
        plainFocus.requestFocus();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(plainFocus.hasPrimaryFocus, isTrue);
        await type(tester, 's');

        secondFocus.requestFocus();
        await tester.pump();
        await tester.pump();
        expect(first.text, _list);
        expect(second.text, 'oats');
      },
    );

    testOnBothMacAndLinux(
      'a second hold told of a field that has the keyboard already lets go '
      'at the next frame',
      (tester) async {
        await fields(tester);
        TypeAhead.hold(ready: () => false);
        await type(tester, 'oat');
        await tester.pump();
        expect(first.text, _list);

        TypeAhead.hold(ready: () => firstFocus.hasPrimaryFocus);
        await tester.pump();
        await tester.pump();
        expect(first.text, 'oat');
      },
    );
  });
  testOnBothMacAndLinux(
    'a question typed right after Kapy AI opens from its key is asked '
    'once, and nothing of it goes into the note (KAP-764)',
    (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final ai = FakeKapyAi();
      await pump(tester, kapyAi: ai);
      await selectAllOfTheList(tester);

      await pressAny(tester, ShortcutAction.toggleKapyAi);
      await type(tester, 'how much');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        [
          for (final call in ai.calls)
            if (call.startsWith('ask:')) call,
        ],
        [startsWith('ask:how much')],
      );
      expect(notes.byId(listId)!.body, _list);
    },
  );

  /// The questions [ai] was asked, as its calls name them.
  List<String> asked(FakeKapyAi ai) => [
    for (final call in ai.calls)
      if (call.startsWith('ask:')) call,
  ];

  testOnBothMacAndLinux(
    'a title typed after New note and a question typed after Kapy AI, both '
    'before the note is made, each go where they were typed for',
    (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final ai = FakeKapyAi();
      final recording = _LateRecording();
      addTearDown(recording.dispose);
      await pump(tester, recording: recording, kapyAi: ai);
      await selectAllOfTheList(tester);
      recording.noteId = listId;

      await press(tester, ShortcutAction.newNote);
      await typeFramed(tester, 'Undo me');
      await pressAny(tester, ShortcutAction.toggleKapyAi);
      await typeFramed(tester, 'what is in my notes');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      recording.finish.complete();
      await tester.pumpAndSettle();

      expect(notes.byId(listId)!.body, _list);
      expect(madeBody(), 'Undo me\n');
      expect(asked(ai), [startsWith('ask:what is in my notes')]);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'kapy-ai-composer',
      );
    },
  );

  testOnBothMacAndLinux(
    'two New notes pressed before the first is made keep each title in its '
    'own note',
    (tester) async {
      final recording = _LateRecording();
      addTearDown(recording.dispose);
      await pump(tester, recording: recording);
      await selectAllOfTheList(tester);
      recording.noteId = listId;

      await press(tester, ShortcutAction.newNote);
      await typeFramed(tester, 'First');
      await press(tester, ShortcutAction.newNote);
      await typeFramed(tester, 'Second');
      recording.finish.complete();
      await tester.pumpAndSettle();

      expect(notes.byId(listId)!.body, _list);
      expect(
        notes.notes.where((note) => note.id != listId).map((n) => n.body),
        unorderedEquals(['First\n', 'Second\n']),
      );
    },
  );

  testOnBothMacAndLinux(
    '⌘J with Kapy AI open beside the note goes to its field, and closes it '
    'from there',
    (tester) async {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
      final ai = FakeKapyAi();
      await pump(tester, kapyAi: ai);
      await pressAny(tester, ShortcutAction.toggleKapyAi);
      await tester.pumpAndSettle();
      await selectAllOfTheList(tester);

      await pressAny(tester, ShortcutAction.toggleKapyAi);
      await type(tester, 'how much');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
      expect(asked(ai), [startsWith('ask:how much')]);
      expect(notes.byId(listId)!.body, _list);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'kapy-ai-composer',
      );

      await pressAny(tester, ShortcutAction.toggleKapyAi);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('kapy-ai-composer'),
      );
    },
  );

  group('a shortcut in turn', () {
    final first = TextEditingController();
    final second = TextEditingController();
    final firstFocus = FocusNode(debugLabel: 'first');
    final secondFocus = FocusNode(debugLabel: 'second');
    final elsewhere = FocusNode(debugLabel: 'elsewhere');

    Future<void> fields(WidgetTester tester) async {
      first.clear();
      second.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Column(
              children: [
                TextField(controller: first, focusNode: firstFocus),
                TextField(controller: second, focusNode: secondFocus),
                Focus(focusNode: elsewhere, child: const SizedBox(height: 8)),
              ],
            ),
          ),
        ),
      );
      elsewhere.requestFocus();
      await tester.pumpAndSettle();
    }

    testOnBothMacAndLinux(
      'waits for the keys before it, and keeps those after it for its own '
      'field, whichever field is ready first',
      (tester) async {
        await fields(tester);
        TypeAhead.hold(ready: () => firstFocus.hasPrimaryFocus);
        await type(tester, 'title');
        TypeAhead.inTurn(() {
          TypeAhead.hold(ready: () => secondFocus.hasPrimaryFocus);
          secondFocus.requestFocus();
        });
        await type(tester, 'question');
        await tester.pump();
        expect(first.text, isEmpty);
        expect(second.text, isEmpty);

        firstFocus.requestFocus();
        await tester.pumpAndSettle();

        expect(first.text, 'title');
        expect(second.text, 'question');
        expect(secondFocus.hasPrimaryFocus, isTrue);
      },
    );

    testOnBothMacAndLinux('runs at once when nothing is kept', (tester) async {
      await fields(tester);
      var ran = 0;
      TypeAhead.inTurn(() => ran++);
      expect(ran, 1);
    });

    testOnBothMacAndLinux(
      'still runs when the field before it never comes, and ⌫ never takes it '
      'back',
      (tester) async {
        await fields(tester);
        var ran = 0;
        TypeAhead.hold(ready: () => firstFocus.hasPrimaryFocus);
        await type(tester, 'lost');
        TypeAhead.inTurn(() {
          ran++;
          TypeAhead.hold(ready: () => secondFocus.hasPrimaryFocus);
          secondFocus.requestFocus();
        });
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await type(tester, 'kept');
        await tester.pump(TypeAhead.readyWait);
        await tester.pumpAndSettle();

        expect(ran, 1);
        expect(first.text, isEmpty);
        expect(second.text, 'kept');
      },
    );
  });
}

/// A recording in [noteId] that is written out only when [finish]
/// completes, as a long one is.
class _LateRecording extends VoiceRecordingController {
  String? noteId;
  final finish = Completer<void>();

  @override
  bool get isRecording => noteId != null;

  @override
  VoiceRecordingSession? get session => switch (noteId) {
    final id? => VoiceRecordingSession(noteId: id),
    null => null,
  };

  @override
  Future<bool> finishRecordingAndFlush({bool discardSilent = false}) =>
      finish.future.then((_) {
        noteId = null;
        notifyListeners();
        return false;
      });
}
