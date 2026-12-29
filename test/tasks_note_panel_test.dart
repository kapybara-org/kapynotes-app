import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/tasks/task_sheet.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart'
    show
        MemoryStore,
        notes,
        prefs,
        pumpApp,
        rates,
        shortcuts,
        showNotesList,
        store;
import 'support/note_driver.dart';
import 'test_fonts.dart';
import 'support/ask_bar.dart';

const _windowMaterial = MethodChannel('kapynotes/window_material');

const _trip = 'Lisbon trip\n☐ Book the train\n☐ Pack the adapters\n☐ Buy euros';
const _deck = 'Quote for the deck\n☐ Book the room\n☐ Send the quote';

final _panel = find.byKey(const ValueKey('task-note-panel'));
final _toggle = find.byKey(const ValueKey('task-note-toggle'));
final _overlay = find.byKey(const ValueKey('task-note-overlay'));

void main() {
  setUpAll(loadTestFonts);

  late Note trip;
  late Note deck;

  setUp(() {
    store = MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    rates = RatesRepository(store);
    shortcuts = ShortcutPrefs(store);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterial, (call) async => false);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterial, null);
    AppPlatform.debugTargetPlatformOverride = null;
  });

  Future<void> pumpTasks(
    WidgetTester tester, {
    Size size = const Size(1600, 900),
  }) async {
    await notes.load();
    trip = notes.create(body: _trip);
    deck = notes.create(body: _deck);
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await library.load();
    await library.reconcileNow();
    await pumpApp(tester, size: size, tasks: library);
    await tester.tap(find.byKey(const ValueKey('rail-tasks')));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, Note note) async {
    await tester.tap(find.byKey(ValueKey('tasks-filter-${note.id}')));
    await tester.pumpAndSettle();
  }

  /// The note the panel shows, or null with no panel.
  String? panelNote(WidgetTester tester) {
    final editor = find.descendant(
      of: _panel,
      matching: find.byType(NoteEditor),
    );
    if (editor.evaluate().isEmpty) return null;
    return tester.widget<NoteEditor>(editor).noteId;
  }

  NoteField panelField(WidgetTester tester) => tester.widget<NoteField>(
    find.descendant(of: _panel, matching: find.byType(NoteField)),
  );

  /// The list's row for [words], not the pair's card or Do now.
  Finder rowOf(String words) => find.ancestor(
    of: find.text(words),
    matching: find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_TaskRow',
    ),
  );

  /// The first of [words] the list shows as a row: the pair takes two tasks
  /// off the rows, and which two is up to the order they were stamped in.
  String inRow(List<String> words) =>
      words.firstWhere((each) => rowOf(each).evaluate().isNotEmpty);

  Future<void> rowMenu(WidgetTester tester, String words) async {
    await tester.tap(
      find.descendant(of: rowOf(words), matching: find.text(words)),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
  }

  String countOf(WidgetTester tester, Note note) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey('tasks-filter-${note.id}')),
        matching: find.byType(Text),
      ),
    ))
      text.data,
  ].last!;

  group('a window', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);

    testWidgets('Show note shows the picked note beside the list and Hide '
        'note puts it away, remembered', (tester) async {
      await pumpTasks(tester);
      expect(_toggle, findsNothing, reason: 'Today names no note to show');
      await pick(tester, trip);
      expect(find.text('Show note'), findsOneWidget);
      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      expect(panelNote(tester), trip.id);
      expect(_overlay, findsNothing, reason: 'a wide window has room for both');
      expect(find.text('Hide note'), findsOneWidget);
      expect(prefs.taskNoteShown, isTrue);
      expect(find.text('Book the train'), findsWidgets);

      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      expect(panelNote(tester), isNull);
      expect(prefs.taskNoteShown, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    for (final (how, leave) in [
      ('hidden', (NotesStore notes, String id) => notes.hide(id)),
      ('archived', (NotesStore notes, String id) => notes.archive(id)),
    ]) {
      testWidgets('a shown note that is $how leaves the panel', (tester) async {
        await pumpTasks(tester);
        await pick(tester, trip);
        await tester.tap(_toggle);
        await tester.pumpAndSettle();
        expect(panelNote(tester), trip.id);

        leave(notes, trip.id);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-note-panel')), findsNothing);
        expect(panelNote(tester), isNull);
        await tester.pump(const Duration(seconds: 5));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    testWidgets("the note's name over the list opens it, and Close and Escape "
        'close it', (tester) async {
      await pumpTasks(tester);
      await pick(tester, trip);
      await tester.tap(find.byKey(const ValueKey('tasks-band-note')));
      await tester.pumpAndSettle();
      expect(panelNote(tester), trip.id);

      await tester.tap(find.byKey(const ValueKey('task-note-close')));
      await tester.pumpAndSettle();
      expect(panelNote(tester), isNull);

      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(panelNote(tester), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a shown note follows the note picked in From notes, and Today '
        "keeps the last one; it's back after a restart", (tester) async {
      await pumpTasks(tester);
      await pick(tester, trip);
      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      await pick(tester, deck);
      expect(panelNote(tester), deck.id);
      await tester.tap(find.byKey(const ValueKey('tasks-filter-all')));
      await tester.pumpAndSettle();
      expect(panelNote(tester), deck.id);

      final restarted = LayoutPrefs(store)..load();
      expect(restarted.taskNoteShown, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a click on a task's note name opens the task, and Show note "
        'in its menu opens the note at the task', (tester) async {
      await pumpTasks(tester);
      final words = inRow([
        'Send the quote',
        'Book the room',
        'Buy euros',
        'Pack the adapters',
      ]);
      final note = _deck.contains(words) ? deck : trip;
      final name = find.descendant(
        of: rowOf(words),
        matching: find.text(note.title),
      );
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(panelNote(tester), isNull);
      expect(find.byType(TaskEditor), findsOneWidget);
      await tester.tap(name, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-menu-Show note')));
      await tester.pumpAndSettle();
      expect(panelNote(tester), note.id);
      await tester.pump(const Duration(seconds: 5));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('ticking in the list shows in the note, and a tick written in '
        'the note shows in the list', (tester) async {
      await pumpTasks(tester);
      await pick(tester, trip);
      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      expect(countOf(tester, trip), '3');

      const words = ['Book the train', 'Pack the adapters', 'Buy euros'];
      final ticked = inRow(words);
      await rowMenu(tester, ticked);
      await tester.tap(find.byKey(const ValueKey('task-menu-Mark done')));
      await tester.pumpAndSettle();
      expect(panelField(tester).controller.text, contains('☑ $ticked'));
      expect(countOf(tester, trip), '2');

      final other = words.firstWhere((each) => each != ticked);
      final text = panelField(tester).controller.text;
      await tester.enterNote(
        text.replaceFirst('☐ $other', '☑ $other'),
        find.descendant(of: _panel, matching: find.byType(NoteField)),
      );
      await tester.pumpAndSettle();
      expect(notes.byId(trip.id)!.body, contains('☑ $other'));
      expect(countOf(tester, trip), '1');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a task's menu: Show note, Edit in place, Copy text and "
        'Open in Notes', (tester) async {
      await pumpTasks(tester);
      final words = inRow(['Pack the adapters', 'Book the train', 'Buy euros']);
      await rowMenu(tester, words);
      for (final entry in [
        'Show note',
        'Open in Notes',
        'Do now',
        'Pick',
        'Move to the end',
        'Mark done',
        'Edit',
        'Copy text',
        'Open task',
        'Delete',
      ]) {
        expect(find.byKey(ValueKey('task-menu-$entry')), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('task-menu-Show note')));
      await tester.pumpAndSettle();
      expect(panelNote(tester), trip.id);
      await tester.tap(find.byKey(const ValueKey('task-note-close')));
      await tester.pumpAndSettle();

      await rowMenu(tester, words);
      await tester.tap(find.byKey(const ValueKey('task-menu-Edit')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('task-row-field')),
      );
      expect(field.controller!.text, words);
      expect(
        field.controller!.selection,
        TextSelection(baseOffset: 0, extentOffset: words.length),
      );
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: find.byKey(const ValueKey('task-row-field')),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-row-field')), findsNothing);

      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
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
      final copy = inRow([
        'Book the room',
        'Send the quote',
        'Buy euros',
        'Book the train',
      ]);
      await rowMenu(tester, copy);
      await tester.tap(find.byKey(const ValueKey('task-menu-Copy text')));
      await tester.pumpAndSettle();
      expect(copied, copy);
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));

      await rowMenu(tester, copy);
      await tester.tap(find.byKey(const ValueKey('task-menu-Open in Notes')));
      await tester.pumpAndSettle();
      expect(find.byType(TasksScreen), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a done task's menu offers Not done", (tester) async {
      await pumpTasks(tester);
      final words = inRow(['Buy euros', 'Pack the adapters', 'Book the train']);
      await rowMenu(tester, words);
      await tester.tap(find.byKey(const ValueKey('task-menu-Mark done')));
      await tester.pumpAndSettle();
      expect(notes.byId(trip.id)!.body, contains('☑ $words'));
      await rowMenu(tester, words);
      expect(find.byKey(const ValueKey('task-menu-Do now')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('task-menu-Not done')));
      await tester.pumpAndSettle();
      expect(notes.byId(trip.id)!.body, contains('☐ $words'));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a note's right-click menu in From notes: Show note, Open in "
        "Notes, Add a task, then the note's own menu", (tester) async {
      await pumpTasks(tester);
      Future<void> noteMenu() async {
        await tester.tap(
          find.byKey(ValueKey('tasks-filter-${deck.id}')),
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
      }

      Finder line(String value) =>
          find.byKey(ValueKey('$value-note-${deck.id}'));

      await noteMenu();
      for (final value in [
        'open-note',
        'open-in-notes',
        'add-task',
        'pin',
        'share',
        'archive',
        'delete',
      ]) {
        expect(line(value), findsOneWidget, reason: value);
      }
      await tester.tap(line('open-note'));
      await tester.pumpAndSettle();
      expect(panelNote(tester), deck.id);
      expect(find.byKey(const ValueKey('tasks-band-note')), findsOneWidget);

      await noteMenu();
      await tester.tap(line('pin'));
      await tester.pumpAndSettle();
      expect(notes.isPinned(deck.id), isTrue);

      await noteMenu();
      expect(line('export'), findsNothing);
      await tester.tap(line('share'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('share-out-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('share-save-file')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-export-chooser')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-export-chooser')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-out-more')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tasks-filter-all')));
      await tester.pumpAndSettle();
      await noteMenu();
      await tester.tap(line('add-task'));
      await tester.pumpAndSettle();
      final add = tester.widget<EditableText>(
        find
            .descendant(
              of: find.byType(TasksScreen),
              matching: find.byType(EditableText),
            )
            .first,
      );
      expect(add.focusNode.hasFocus, isTrue);
      expect(find.byKey(const ValueKey('tasks-band-note')), findsOneWidget);

      await noteMenu();
      await tester.tap(line('open-in-notes'));
      await tester.pumpAndSettle();
      expect(find.byType(TasksScreen), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('dragging the edge widens the note, and the width is kept', (
      tester,
    ) async {
      await pumpTasks(tester);
      await pick(tester, trip);
      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('side-panel-edge')),
        const Offset(-80, 0),
      );
      await tester.pumpAndSettle();
      expect(
        prefs.taskNoteWidth,
        greaterThan(LayoutPrefs.defaultTaskNoteWidth),
      );
      expect((LayoutPrefs(store)..load()).taskNoteWidth, prefs.taskNoteWidth);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a window too narrow for both lays the note over the list; a '
        'click outside or Escape closes it', (tester) async {
      await pumpTasks(tester, size: const Size(1100, 760));
      await pick(tester, trip);
      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      expect(_overlay, findsOneWidget);
      expect(panelNote(tester), trip.id);
      final list = tester.getTopLeft(find.text('Book the train').first);
      await tester.tapAt(list);
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
      expect(prefs.taskNoteShown, isFalse);

      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      expect(_overlay, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a task's panel takes the edge, and the note comes back as "
        'it closes', (tester) async {
      await pumpTasks(tester);
      await pick(tester, trip);
      await tester.tap(_toggle);
      await tester.pumpAndSettle();
      final words = inRow(['Buy euros', 'Pack the adapters', 'Book the train']);
      final row = tester.getRect(rowOf(words));
      final note = tester.getRect(_panel);
      await rowMenu(tester, words);
      await tester.tap(find.byKey(const ValueKey('task-menu-Open task')));
      await tester.pumpAndSettle();
      final details = find.byKey(const ValueKey('task-panel'));
      expect(details, findsOneWidget);
      expect(panelNote(tester), isNull);
      expect(tester.getRect(details).left, lessThanOrEqualTo(note.left));
      expect(tester.getRect(rowOf(words)), row, reason: 'the list stays put');
      await tester.tap(find.byKey(const ValueKey('task-done')));
      await tester.pumpAndSettle();
      expect(panelNote(tester), trip.id);
      expect(tester.getRect(rowOf(words)), row);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  group('a phone', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);

    Future<void> pumpPhone(WidgetTester tester) async {
      await notes.load();
      trip = notes.create(body: _trip);
      deck = notes.create(body: _deck);
      await pumpApp(
        tester,
        size: const Size(393, 852),
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        ),
      );
      await showNotesList(tester);
      await tester.tap(find.byKey(const ValueKey('bar-tasks')));
      await tester.pumpAndSettle();
    }

    Future<void> narrowTo(WidgetTester tester, Note note) async {
      await openPageFilters(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('tasks-filter-menu-${note.id}')));
      await tester.pumpAndSettle();
    }

    Finder phoneRowOf(String words) => find.ancestor(
      of: find.text(words),
      matching: find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_PhoneTaskRow',
      ),
    );

    String phoneRow(List<String> words) =>
        words.firstWhere((each) => phoneRowOf(each).evaluate().isNotEmpty);

    String? shownNote(WidgetTester tester) {
      final editor = find.byType(NoteEditor).hitTestable();
      if (editor.evaluate().isEmpty) return null;
      return tester.widget<NoteEditor>(editor.first).noteId;
    }

    testWidgets("the note's name over its tasks opens the note, and Back "
        'comes back to the list as it was', (tester) async {
      await pumpPhone(tester);
      await narrowTo(tester, trip);
      final title = find.byKey(const ValueKey('tasks-phone-note-title'));
      expect(
        find.descendant(of: title, matching: find.text('Lisbon trip')),
        findsOneWidget,
      );
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(shownNote(tester), trip.id);

      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.byType(TasksScreen).hitTestable(), findsOneWidget);
      expect(title, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("Open note in a task's menu opens the note at the task", (
      tester,
    ) async {
      await pumpPhone(tester);
      final words = phoneRow([
        'Send the quote',
        'Book the room',
        'Buy euros',
        'Pack the adapters',
      ]);
      final note = _deck.contains(words) ? deck : trip;
      final body = note == deck ? _deck : _trip;
      await tester.longPress(
        find.descendant(of: phoneRowOf(words), matching: find.text(note.title)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-menu-Open note')));
      await tester.pumpAndSettle();
      expect(shownNote(tester), note.id);
      expect(prefs.caretIn(note.id), body.indexOf(words) + words.length);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("a long press on a task or on the note's name gives its menu "
        'as a sheet', (tester) async {
      await pumpPhone(tester);
      final words = phoneRow([
        'Buy euros',
        'Pack the adapters',
        'Book the train',
      ]);
      await tester.longPress(
        find.descendant(of: phoneRowOf(words), matching: find.text(words)),
      );
      await tester.pumpAndSettle();
      for (final entry in [
        'Open note',
        'Do now',
        'Mark done',
        'Copy text',
        'Delete',
      ]) {
        expect(find.byKey(ValueKey('task-menu-$entry')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('task-menu-Open task')), findsNothing);
      expect(
        find.byKey(const ValueKey('task-menu-Open in Notes')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('task-menu-Mark done')));
      await tester.pumpAndSettle();
      expect(notes.byId(trip.id)!.body, contains('☑ $words'));

      await narrowTo(tester, deck);
      await tester.longPress(
        find.byKey(const ValueKey('tasks-phone-note-title')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('open-in-notes-note-${deck.id}')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('pin-note-${deck.id}')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('open-in-notes-note-${deck.id}')));
      await tester.pumpAndSettle();
      expect(shownNote(tester), deck.id);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
