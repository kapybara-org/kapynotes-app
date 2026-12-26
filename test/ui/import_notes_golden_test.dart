import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/import/apple_channel.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_session.dart';
import 'package:kapy_notes/import/sources/microsoft_todo.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'import-notes-golden-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

const _apple = MethodChannel(AppleImportChannel.channelName);

/// Microsoft To Do, signed in at once: its lists, or [fault].
class _Todo implements TodoConnection {
  _Todo({this.fault});

  final Exception? fault;

  @override
  Future<TodoReader> open() async {
    if (fault case final fault?) throw fault;
    return _TodoReader();
  }

  @override
  Future<void> cancel() async {}
}

class _TodoReader implements TodoReader {
  @override
  Future<List<TodoList>> lists({
    void Function(int done, int total)? progress,
  }) async => [
    TodoList(
      id: 'tasks',
      name: 'Tasks',
      kind: TodoListKind.tasks,
      tasks: [
        const TodoTask(title: 'Renew passport'),
        const TodoTask(title: 'Call the plumber'),
        for (var i = 0; i < 4; i++) TodoTask(title: 'Old $i', done: true),
      ],
    ),
    TodoList(
      id: 'groceries',
      name: 'Groceries',
      tasks: [for (var i = 0; i < 12; i++) TodoTask(title: 'Item $i')],
    ),
    TodoList(
      id: 'house',
      name: 'House',
      tasks: [
        for (var i = 0; i < 3; i++) TodoTask(title: 'Fix $i', done: true),
      ],
    ),
    const TodoList(
      id: 'mail',
      name: 'Flagged email',
      kind: TodoListKind.flaggedEmail,
      tasks: [
        TodoTask(title: 'Re: invoice'),
        TodoTask(title: 'Re: lunch'),
      ],
    ),
  ];

  @override
  Future<void> close() async {}
}

/// D2 on a Mac and P2 on an iPhone, the apps each lists with their logos;
/// D6's Notes and P8's Reminders when the person hasn't allowed them;
/// Microsoft To Do's lists to pick from, and a work account not allowed.
/// Each in dark and light.
void main() {
  setUpAll(loadTestFonts);
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_apple, null);
  });

  for (final (platform, size, board, opens) in [
    (TargetPlatform.macOS, const Size(1280, 800), 'd2_macos', null),
    (TargetPlatform.iOS, const Size(393, 852), 'p2_ios', null),
    (
      TargetPlatform.macOS,
      const Size(1280, 800),
      'd6_notes_not_allowed_macos',
      'appleNotes',
    ),
    (
      TargetPlatform.iOS,
      const Size(393, 852),
      'p8_reminders_not_allowed_ios',
      'reminders',
    ),
    (
      TargetPlatform.macOS,
      const Size(1280, 800),
      'd7_todo_lists_macos',
      'microsoftTodo',
    ),
    (
      TargetPlatform.iOS,
      const Size(393, 852),
      'p9_todo_lists_ios',
      'microsoftTodo',
    ),
    (
      TargetPlatform.macOS,
      const Size(1280, 800),
      'd8_todo_not_allowed_macos',
      'microsoftTodo',
    ),
  ]) {
    for (final dark in [true, false]) {
      final name = '${board}_${dark ? 'dark' : 'light'}';
      testWidgets('the import dialog, $name', (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              _apple,
              (call) async => throw PlatformException(code: 'denied'),
            );
        AppPlatform.debugTargetPlatformOverride = platform;
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final temp = await tester.runAsync(
          () => Directory.systemTemp.createTemp('kapy-import-golden'),
        );
        addTearDown(() => temp!.delete(recursive: true));
        final notes = NotesStore(
          _MemoryStore(),
          blobs: BlobStore(directory: temp!),
        );
        await tester.runAsync(notes.load);

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? KapyTheme.dark() : KapyTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showImportNotes(
                      context,
                      notes: notes,
                      sources: [
                        ...importSources(),
                        MicrosoftTodoSource(
                          _Todo(
                            fault: board.contains('not_allowed')
                                ? const ImportNotAllowed(
                                    ImportApp.microsoftTodo,
                                  )
                                : null,
                          ),
                          now: () => DateTime(2026, 12, 26),
                        ),
                      ],
                    ),
                    child: const Text('go'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        if (opens != null) {
          final tile = find.byKey(ValueKey('import-app-$opens'));
          await tester.ensureVisible(tile);
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('import-read')));
          await tester.pumpAndSettle();
        }

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/import_$name.png'),
        );
      });
    }
  }
}
