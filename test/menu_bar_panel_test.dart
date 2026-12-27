import 'dart:async';
import 'dart:io';
import 'dart:ui'
    show
        FlutterView,
        Scene,
        SemanticsAction,
        SemanticsActionEvent,
        SemanticsUpdate;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/voice_recorder.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/billing/note_limit.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';
import 'package:kapy_notes/core/menu_bar_panel.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/keycap.dart';
import 'package:kapy_notes/ui/menu_bar_panel.dart';
import 'package:kapy_notes/ui/tasks/task_marks.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'support/back_forward.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'menu-bar-panel-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// The plan's answers, without an account behind them.
class _Limit extends ChangeNotifier implements NoteLimit {
  _Limit({this.limit});

  @override
  final int? limit;

  @override
  bool canCreate = true;

  final Set<String> locked = {};

  @override
  bool isLocked(Note note) => locked.contains(note.id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ThemeData _themed(Brightness brightness, CalcPalette? palette) {
  final theme = brightness == Brightness.light
      ? KapyTheme.light()
      : KapyTheme.dark();
  return palette == null ? theme : theme.copyWith(extensions: [palette]);
}

void main() {
  setUpAll(loadTestFonts);

  late DateTime clock;
  late _MemoryStore store;
  late NotesStore notes;
  late TaskLibrary library;
  late TasksController tasks;
  late LayoutPrefs prefs;
  late ShortcutPrefs shortcuts;
  late MenuBarPanelController controller;
  late List<String> window;
  late _Limit limit;
  late Set<String> viewOnly;
  late _SilentRecorder recorder;
  late VoiceRecordingController recording;
  late Set<ShortcutAction> taken;
  NextMeetings? meetings;
  late List<Uri> joined;

  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    clock = DateTime(2026, 11, 18, 15, 43);
    store = _MemoryStore();
    notes = NotesStore(store, now: () => clock);
    library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => clock,
    );
    await notes.load();
    limit = _Limit(limit: 20);
    viewOnly = {};
    taken = {};
    bool canEdit(Note note) => panelCanEdit(
      note,
      limit: limit,
      canEditShared: (note) => !viewOnly.contains(note.id),
    );
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: canEdit,
      now: () => clock,
    );
    prefs = LayoutPrefs(store)..load();
    shortcuts = ShortcutPrefs(store)..load();
    controller = MenuBarPanelController(
      channel: const MethodChannel('test/menubar_panel'),
    );
    window = [];
    meetings = null;
    joined = [];
    recorder = _SilentRecorder();
    recording = VoiceRecordingController(
      recorder: recorder,
      tempDirectory: Directory.systemTemp,
    );
  });

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    recording.dispose();
    controller.dispose();
    tasks.dispose();
    library.dispose();
  });

  void later([Duration by = const Duration(minutes: 1)]) =>
      clock = clock.add(by);

  /// Past DocStore's write delay too, so no timer outlives the test.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
  }

  MenuBarPanel panelFor(int opening) => MenuBarPanel(
    key: ValueKey(opening),
    controller: controller,
    notes: notes,
    tasks: tasks,
    prefs: prefs,
    shortcuts: shortcuts,
    canEdit: (note) => panelCanEdit(
      note,
      limit: limit,
      canEditShared: (note) => !viewOnly.contains(note.id),
    ),
    inWindow: (act) async => act((
      openNote: (id) => window.add('note $id'),
      openNewNote: (id) => window.add('new note $id'),
      openTasks: () => window.add('tasks'),
      openTask: (id) => window.add('task $id'),
      openMeeting: (id) => window.add('meeting $id'),
      showMeeting: (event) => window.add('show meeting ${event.title}'),
      find: () => window.add('find'),
      newTask: () => window.add('new task'),
      openSettings: () => window.add('settings'),
      openKeepRunning: () => window.add('keep running'),
      explainNoteLimit: () => window.add('limit'),
    )),
    isTaken: taken.contains,
    noteLimit: limit,
    recording: recording,
    meetings: meetings,
    openLink: (link) async {
      joined.add(link);
      return true;
    },
    now: () => clock,
  );

  CalendarEvent meeting(
    String title,
    DateTime start, {
    Uri? link,
    String? place,
  }) => CalendarEvent(
    kind: CalendarKind.google,
    accountId: 'a',
    calendarId: 'c',
    eventId: title,
    title: title,
    start: start.toUtc(),
    end: start.add(const Duration(minutes: 45)).toUtc(),
    videoLink: link,
    location: place,
  );

  /// The calendars hold [events]; the panel lists what the menu bar read.
  /// Reading looks at the clock on a timer, so the test ends it itself.
  Future<NextMeetings> meetingsOf(List<CalendarEvent> events) async {
    final next = NextMeetings(
      read: (from, to) async => events,
      isOn: () => true,
      now: () => clock,
    );
    await next.start();
    return meetings = next;
  }

  Future<void> pumpPanel(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    int opening = 0,
    bool beside = false,
    CalcPalette? palette,
  }) async {
    // Loaded inside the test's fake clock: a future made in setUp is never
    // awaited to the end in here.
    await library.load();
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final panel = MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _themed(brightness, palette),
      home: panelFor(opening),
    );
    // As in the app: the panel in its own view, beside the window's.
    await tester.pumpWidget(
      beside
          ? ViewCollection(
              views: [
                View(
                  view: tester.view,
                  child: Semantics(
                    label: 'Window',
                    textDirection: TextDirection.ltr,
                    child: const SizedBox(),
                  ),
                ),
                View(view: _PanelView(tester.view), child: panel),
              ],
            )
          : panel,
      wrapWithView: !beside,
    );
    await settle(tester);
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const ValueKey('menu-bar-field')), text);
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, {bool meta = false}) async {
    if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settle(tester);
  }

  Finder field(String hint) => find.descendant(
    of: find.byKey(const ValueKey('menu-bar-field')),
    matching: find.text(hint),
  );

  /// A note with these tasks, which Tasks has taken in before the clock
  /// moves on, so that the list keeps the order they were written in.
  Future<Note> withTasks(String title, List<String> lines) async {
    final note = notes.create(
      body: [title, ...lines.map((l) => '☐ $l')].join('\n'),
    );
    await tasks.reconcileNow();
    later();
    return note;
  }

  for (final by in StepBy.values) {
    testWidgets('${by.name}: a swipe or the mouse buttons turn between Notes '
        'and Tasks, on the Mac, the one with the panel', (tester) async {
      asDesktop();
      await pumpPanel(tester);
      final panel = find.byKey(const ValueKey('menu-bar-panel'));
      expect(prefs.menuBarOpensTasks, isFalse);

      await stepOver(tester, panel, BackForwardStep.forward, by);
      expect(prefs.menuBarOpensTasks, isTrue);
      await stepOver(tester, panel, BackForwardStep.forward, by);
      expect(prefs.menuBarOpensTasks, isTrue, reason: 'Tasks is the last');
      await stepOver(tester, panel, BackForwardStep.back, by);
      expect(prefs.menuBarOpensTasks, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  group('tabs', () {
    testWidgets('a first run opens on Notes', (tester) async {
      await pumpPanel(tester);
      expect(field('Write a note…'), findsOneWidget);
      expect(find.byKey(const ValueKey('menu-bar-empty')), findsOneWidget);
    });

    testWidgets('it opens on the tab used last, and ⌘1 and ⌘2 switch', (
      tester,
    ) async {
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-tab-tasks')));
      await settle(tester);
      expect(field('Add a task…'), findsOneWidget);
      expect(prefs.menuBarOpensTasks, isTrue);
      expect(store.data['menuBarOpensTasks.v1'], isTrue);

      await pumpPanel(tester, opening: 1);
      expect(field('Add a task…'), findsOneWidget, reason: 'reopens on Tasks');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);
      expect(field('Write a note…'), findsOneWidget);
      expect(prefs.menuBarOpensTasks, isFalse);
    });

    testWidgets('an accessibility press on Tasks switches to it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpPanel(tester, beside: true);
      final tab = tester.getSemantics(
        find.byKey(const ValueKey('menu-bar-tab-tasks')),
      );
      // The macOS engine names the window's view in every action.
      tester.binding.platformDispatcher.onSemanticsActionEvent!(
        SemanticsActionEvent(
          type: SemanticsAction.tap,
          viewId: tester.view.viewId,
          nodeId: tab.id,
        ),
      );
      await settle(tester);
      expect(field('Add a task…'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets(
      "weighs its text for the panel's own screen, not the window's",
      (tester) async {
        await library.load();
        AppWeight.mode = ThemeMode.dark;
        addTearDown(() => AppWeight.mode = ThemeMode.system);
        tester.view.physicalSize = const Size(720, 1200);
        addTearDown(tester.view.reset);
        final view = _PanelView(tester.view);
        final shown = _ShownPanel(view);
        addTearDown(shown.dispose);

        List<String> drawn() {
          final weights = <String>[];
          void add(String text, TextStyle? style) {
            for (final axis in style?.fontVariations ?? const []) {
              if (axis.axis == 'wght') weights.add('$text: ${axis.value}');
            }
          }

          final panel = find.byType(MenuBarPanel);
          for (final text in tester.widgetList<RichText>(
            find.descendant(of: panel, matching: find.byType(RichText)),
          )) {
            text.text.visitChildren((span) {
              add(span.toPlainText(), span.style);
              return true;
            });
          }
          for (final field in tester.widgetList<EditableText>(
            find.descendant(of: panel, matching: find.byType(EditableText)),
          )) {
            add('field', field.style);
          }
          return weights;
        }

        Future<List<List<String>>> on({
          required double window,
          required double panel,
        }) async {
          view.ratio = panel;
          tester.view.devicePixelRatio = window;
          final weights = <List<String>>[];
          for (final tasksTab in [false, true]) {
            prefs.menuBarOpensTasks = tasksTab;
            await tester.pumpWidget(
              ViewCollection(
                views: [
                  View(view: tester.view, child: const SizedBox()),
                  MenuBarPanelView(
                    controller: shown,
                    look: ({ratio}) => (
                      light: KapyTheme.light(ratio: ratio),
                      dark: KapyTheme.dark(ratio: ratio),
                      mode: ThemeMode.dark,
                    ),
                    lookChanges: Listenable.merge(const []),
                    panel: (context) => panelFor(tasksTab ? 1 : 0),
                  ),
                ],
              ),
              wrapWithView: false,
            );
            await settle(tester);
            weights.add(drawn());
          }
          return weights;
        }

        await withTasks('Freelance', ['Send the March invoice']);
        final standard = await on(window: 1, panel: 1);
        final retina = await on(window: 2, panel: 2);
        expect(standard.expand((tab) => tab), isNotEmpty);
        expect(retina, isNot(standard));
        expect(await on(window: 2, panel: 1), standard);
        expect(await on(window: 1, panel: 2), retina);

        expect(drawn(), retina.last);
        view.ratio = 1;
        tester.binding.handleMetricsChanged();
        await settle(tester);
        expect(
          drawn(),
          standard.last,
          reason: 'the Tasks tab, moved to a standard screen',
        );
      },
    );

    testWidgets('a key in the panel is weighed for the panel’s screen too', (
      tester,
    ) async {
      await library.load();
      AppWeight.mode = ThemeMode.light;
      addTearDown(() => AppWeight.mode = ThemeMode.system);
      tester.view.physicalSize = const Size(720, 1200);
      addTearDown(tester.view.reset);
      final view = _PanelView(tester.view);
      final shown = _ShownPanel(view);
      addTearDown(shown.dispose);

      Future<List<String>> on({
        required double window,
        required double panel,
      }) async {
        view.ratio = panel;
        tester.view.devicePixelRatio = window;
        prefs.menuBarOpensTasks = false;
        await tester.pumpWidget(
          ViewCollection(
            views: [
              View(view: tester.view, child: const SizedBox()),
              MenuBarPanelView(
                controller: shown,
                look: ({ratio}) => (
                  light: KapyTheme.light(ratio: ratio),
                  dark: KapyTheme.dark(ratio: ratio),
                  mode: ThemeMode.light,
                ),
                lookChanges: Listenable.merge(const []),
                panel: (context) => panelFor(0),
              ),
            ],
          ),
          wrapWithView: false,
        );
        await settle(tester);
        await tester.enterText(
          find
              .descendant(
                of: find.byType(MenuBarPanel),
                matching: find.byType(EditableText),
              )
              .first,
          'Lisbon',
        );
        await settle(tester);
        final weights = <String>[];
        for (final text in tester.widgetList<RichText>(
          find.descendant(
            of: find.byType(Keycap),
            matching: find.byType(RichText),
          ),
        )) {
          text.text.visitChildren((span) {
            for (final axis in span.style?.fontVariations ?? const []) {
              if (axis.axis == 'wght') {
                weights.add('${span.toPlainText()}: ${axis.value}');
              }
            }
            return true;
          });
        }
        return weights;
      }

      final standard = await on(window: 1, panel: 1);
      final retina = await on(window: 2, panel: 2);
      expect(standard, isNotEmpty);
      expect(retina, isNot(standard));
      expect(await on(window: 2, panel: 1), standard);
    });

    testWidgets('each tab keeps its own draft, and so does closing', (
      tester,
    ) async {
      await pumpPanel(tester);
      await type(tester, 'Half a thought');
      await tester.tap(find.byKey(const ValueKey('menu-bar-tab-tasks')));
      await settle(tester);
      await type(tester, 'Call the bank');
      await tester.tap(find.byKey(const ValueKey('menu-bar-tab-notes')));
      await settle(tester);
      expect(find.text('Half a thought'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpPanel(tester, opening: 1);
      expect(find.text('Half a thought'), findsOneWidget);
      expect(controller.taskDraft.text, 'Call the bank');
      expect(notes.notes, isEmpty, reason: 'Esc saves nothing');
    });
  });

  group('capture to a note', () {
    testWidgets('Return saves a note named by its first line', (tester) async {
      await pumpPanel(tester);
      await type(tester, 'Groceries\nmilk and eggs');
      expect(
        find.text('Save'),
        findsOneWidget,
        reason: 'the hint while typing',
      );
      await press(tester);

      expect(notes.notes.single.title, 'Groceries');
      expect(notes.notes.single.body, 'Groceries\nmilk and eggs');
      expect(controller.noteDraft.text, isEmpty);
      expect(find.text('Saved to Notes'), findsOneWidget);
      expect(window, isEmpty, reason: 'the panel stays put');
      expect(find.text('Groceries'), findsOneWidget, reason: 'top of Recent');

      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Saved to Notes'), findsNothing);
    });

    testWidgets('⌘Return saves and opens it', (tester) async {
      await pumpPanel(tester);
      await type(tester, 'Trip to Goa');
      await press(tester, meta: true);
      expect(window, ['new note ${notes.notes.single.id}']);
    });

    testWidgets('an empty field saves nothing', (tester) async {
      await pumpPanel(tester);
      await type(tester, '   ');
      await press(tester);
      expect(notes.notes, isEmpty);
    });

    testWidgets('the mic records into a new note, and only on Notes', (
      tester,
    ) async {
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-mic')));
      await tester.pump();

      expect(recording.isRecording, isTrue);
      expect(recording.session!.noteId, notes.notes.single.id);
      expect(find.byKey(const ValueKey('menu-bar-recording')), findsOneWidget);
      // Cancelling deletes the file, and real I/O never completes inside the
      // fake-async zone that testWidgets runs in.
      await tester.runAsync(recording.cancel);
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(find.byKey(const ValueKey('menu-bar-mic')), findsNothing);
    });

    testWidgets('without the microphone, the empty note goes again', (
      tester,
    ) async {
      recorder.permitted = false;
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-mic')));
      await tester.pump();

      expect(recording.isRecording, isFalse);
      expect(notes.notes, isEmpty);
      expect(
        find.text('Kapy Notes needs microphone access to record'),
        findsOneWidget,
      );
    });

    testWidgets('with no microphone at all, it says so and makes nothing', (
      tester,
    ) async {
      recorder.microphone = false;
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-mic')));
      await tester.pump();

      expect(recording.isRecording, isFalse);
      expect(recorder.startedAt, isNull);
      expect(notes.notes, isEmpty);
      expect(find.text('No microphone found'), findsOneWidget);
    });

    testWidgets('a silent microphone stops the clock and asks; Discard keeps '
        'neither clip nor note', (tester) async {
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-mic')));
      await tester.pump();
      for (var tenth = 0; tenth < 80; tenth++) {
        recorder._amplitude.add(-160);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('No sound coming in'), findsOneWidget);
      expect(find.text('0:05'), findsOneWidget);
      expect(find.byKey(const ValueKey('menu-bar-stop')), findsNothing);
      expect(recording.isRecording, isTrue);

      await tester.tap(find.byKey(const ValueKey('menu-bar-discard-silent')));
      for (var wait = 0; wait < 100 && notes.notes.isNotEmpty; wait++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(recording.isRecording, isFalse);
      expect(notes.notes, isEmpty);
    });

    testWidgets('a silent microphone kept on is told, and Stop keeps neither '
        'clip nor note (KAP-424)', (tester) async {
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-mic')));
      await tester.pump();
      for (var tenth = 0; tenth < 60; tenth++) {
        recorder._amplitude.add(-160);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.byKey(const ValueKey('menu-bar-keep')));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('No sound coming in'), findsOneWidget);
      expect(find.text('0:08'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('menu-bar-stop')));
      final told = find.text('Nothing saved: the microphone was silent');
      for (var wait = 0; wait < 100 && told.evaluate().isEmpty; wait++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(told, findsOneWidget);
      expect(find.text('Saved to Notes'), findsNothing);
      expect(recording.isRecording, isFalse);
      expect(notes.notes, isEmpty);
    });

    testWidgets('a silent Stop keeps the note when someone wrote in it '
        'meanwhile (KAP-424)', (tester) async {
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-mic')));
      await tester.pump();
      for (var tenth = 0; tenth < 60; tenth++) {
        recorder._amplitude.add(-160);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.byKey(const ValueKey('menu-bar-keep')));
      await tester.pump();
      final id = notes.notes.single.id;
      notes.updateBody(id, 'Typed in the main window');

      await tester.tap(find.byKey(const ValueKey('menu-bar-stop')));
      final told = find.text('Nothing saved: the microphone was silent');
      for (var wait = 0; wait < 100 && told.evaluate().isEmpty; wait++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(told, findsOneWidget);
      expect(notes.byId(id)?.body, 'Typed in the main window');
    });

    testWidgets('Discard keeps the note when someone wrote in it meanwhile '
        '(KAP-978)', (tester) async {
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-mic')));
      await tester.pump();
      for (var tenth = 0; tenth < 60; tenth++) {
        recorder._amplitude.add(-160);
        await tester.pump(const Duration(milliseconds: 100));
      }
      final id = notes.notes.single.id;
      notes.updateBody(id, 'Typed in the main window');

      // Thrown away once the marker beside the clip has gone.
      final clip = recorder.startedAt!;
      final marker = File('${clip.substring(0, clip.lastIndexOf('.'))}.json');
      expect(marker.existsSync(), isTrue);
      await tester.tap(find.byKey(const ValueKey('menu-bar-discard-silent')));
      for (var wait = 0; wait < 100 && marker.existsSync(); wait++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      for (var settle = 0; settle < 3; settle++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(recording.isRecording, isFalse);
      expect(notes.byId(id)?.body, 'Typed in the main window');
    });

    testWidgets('on the Free plan at its limit, no note is made', (
      tester,
    ) async {
      limit.canCreate = false;
      await pumpPanel(tester);
      await type(tester, 'One too many');
      await press(tester);

      expect(notes.notes, isEmpty);
      expect(find.text('The Free plan keeps 20 notes.'), findsOneWidget);
      expect(controller.noteDraft.text, 'One too many', reason: 'kept');
      await tester.tap(find.byKey(const ValueKey('menu-bar-link-Upgrade')));
      await tester.pump();
      expect(window, ['limit']);
    });
  });

  group('capture to a task', () {
    setUp(() => prefs.menuBarOpensTasks = true);

    testWidgets('with no note, it goes to the end of Tasks', (tester) async {
      await withTasks('Freelance', ['Send the March invoice']);
      await pumpPanel(tester);
      later();
      await type(tester, 'Return the library books');
      expect(find.text('Add to Tasks'), findsOneWidget);
      await press(tester);

      final open = tasks.read().open;
      expect(open.last.words, 'Return the library books');
      expect(open.last.note.title, 'Tasks');
      expect(find.text('Added to Tasks'), findsOneWidget);
      expect(find.text('No note'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('menu-bar-link-Undo')));
      await settle(tester);
      expect(tasks.read().open.map((item) => item.words), [
        'Send the March invoice',
      ]);
    });

    testWidgets('into the chosen note, which stays chosen', (tester) async {
      final budget = await withTasks('Home budget', [
        'Pay the electricity bill',
      ]);
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-note-chip')));
      await settle(tester);
      await tester.tap(find.byKey(ValueKey('menu-bar-pick-${budget.id}')));
      await settle(tester);

      await type(tester, 'Call the bank about the card');
      await press(tester);
      await type(tester, 'Book the car service');
      await press(tester);

      expect(
        notes.byId(budget.id)!.body,
        endsWith('☐ Call the bank about the card\n☐ Book the car service'),
      );
      expect(controller.taskNoteId, budget.id);
    });

    testWidgets('what is typed ends 8 px before the note chip', (tester) async {
      final budget = await withTasks('Home budget', [
        'Pay the electricity bill',
      ]);
      controller.taskNoteId = budget.id;
      await pumpPanel(tester);
      await type(tester, 'Call the bank about the card and the standing order');

      final field = tester.getRect(
        find.byKey(const ValueKey('menu-bar-field')),
      );
      final chip = tester.getRect(
        find.byKey(const ValueKey('menu-bar-note-chip')),
      );
      expect(chip.left - field.right, greaterThanOrEqualTo(8));
    });

    testWidgets('⌘Return adds and opens its note, or Tasks', (tester) async {
      final budget = await withTasks('Home budget', [
        'Pay the electricity bill',
      ]);
      await pumpPanel(tester);
      await type(tester, 'Buy coffee beans');
      await press(tester, meta: true);
      expect(window, ['tasks']);

      controller.taskNoteId = budget.id;
      await pumpPanel(tester, opening: 1);
      await type(tester, 'Book the car service');
      await press(tester, meta: true);
      expect(window, ['tasks', 'note ${budget.id}']);
    });

    testWidgets('on the Free plan at its limit, no Tasks note is made', (
      tester,
    ) async {
      limit.canCreate = false;
      await pumpPanel(tester);
      await type(tester, 'Buy coffee beans');
      await press(tester);
      expect(notes.notes, isEmpty);
      expect(find.text('The Free plan keeps 20 notes.'), findsOneWidget);
    });

    testWidgets('the note picker leaves out what cannot take a task', (
      tester,
    ) async {
      final mine = await withTasks('Groceries', []);
      final locked = await withTasks('Old plan', []);
      limit.locked.add(locked.id);
      final shared = notes.create(
        body: 'Team offsite',
        spaceId: 'space',
        contentKey: Uint8List(32),
      );
      viewOnly.add(shared.id);
      final hidden = await withTasks('Diary', []);
      notes.hide(hidden.id);

      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-note-chip')));
      await settle(tester);
      expect(find.byKey(ValueKey('menu-bar-pick-${mine.id}')), findsOneWidget);
      for (final note in [locked, shared, hidden]) {
        expect(find.byKey(ValueKey('menu-bar-pick-${note.id}')), findsNothing);
      }
    });

    testWidgets('the note picker leaves out the Tasks note, which No note '
        'already puts a task in (KAP-562)', (tester) async {
      final mine = await withTasks('Groceries', []);
      final home = await withTasks('Tasks', ['Call Arjun']);

      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-note-chip')));
      await settle(tester);
      expect(find.byKey(ValueKey('menu-bar-pick-${mine.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('menu-bar-pick-${home.id}')), findsNothing);
    });
  });

  group('the Tasks tab', () {
    setUp(() => prefs.menuBarOpensTasks = true);

    testWidgets('checking a task keeps its row until the panel closes', (
      tester,
    ) async {
      await withTasks('Home budget', [
        'Pay the electricity bill',
        'Renew passport',
      ]);
      await pumpPanel(tester);
      expect(find.text('0 of 2 done'), findsOneWidget);
      final item = tasks.read().open.first;

      final check = find.byKey(ValueKey('menu-bar-check-${item.id}'));
      TaskTick tick() => tester.widget<TaskTick>(
        find.descendant(of: check, matching: find.byType(TaskTick)),
      );
      expect(tick().done, isFalse);
      expect(
        tester.getSize(
          find.descendant(of: check, matching: find.byType(TaskTick)),
        ),
        const Size.square(16),
      );
      expect(tester.getSize(check).height, 28);
      expect(tester.getSize(check).width, 27);

      // Just off the circle still checks it.
      final circle = tester.getRect(
        find.descendant(of: check, matching: find.byType(TaskTick)),
      );
      await tester.tapAt(circle.centerRight + const Offset(6, 0));
      await settle(tester);
      expect(notes.notes.single.body, contains('☑ Pay the electricity bill'));
      await tester.tapAt(circle.bottomCenter + const Offset(0, 4));
      await settle(tester);
      expect(notes.notes.single.body, contains('☐ Pay the electricity bill'));

      await tester.tap(check);
      await settle(tester);
      expect(notes.notes.single.body, contains('☑ Pay the electricity bill'));
      expect(find.text('Pay the electricity bill'), findsOneWidget);
      expect(find.text('1 of 2 done'), findsOneWidget);
      expect(tick().done, isTrue);

      await tester.tap(find.byKey(ValueKey('menu-bar-check-${item.id}')));
      await settle(tester);
      expect(notes.notes.single.body, contains('☐ Pay the electricity bill'));

      await tester.tap(find.byKey(ValueKey('menu-bar-check-${item.id}')));
      await settle(tester);
      await pumpPanel(tester, opening: 1);
      expect(find.text('Pay the electricity bill'), findsNothing);
    });

    testWidgets('Space checks the row the arrow keys are on', (tester) async {
      await withTasks('Home budget', ['Pay the electricity bill']);
      await pumpPanel(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(tester);
      expect(notes.notes.single.body, contains('☑ Pay the electricity bill'));
    });

    testWidgets('locked and view-only notes show their tasks, unchecked', (
      tester,
    ) async {
      final locked = await withTasks('Old plan', ['Archive the drafts']);
      limit.locked.add(locked.id);
      final shared = notes.create(
        body: 'Team offsite\n☐ Draft the Q1 hiring plan',
        spaceId: 'space',
        contentKey: Uint8List(32),
      );
      viewOnly.add(shared.id);
      await tasks.reconcileNow();
      await pumpPanel(tester);

      for (final item in tasks.read().open) {
        await tester.tap(find.byKey(ValueKey('menu-bar-check-${item.id}')));
        await settle(tester);
      }
      expect(notes.byId(locked.id)!.body, contains('☐ Archive the drafts'));
      expect(notes.byId(shared.id)!.body, contains('☐ Draft the Q1'));
      expect(find.text('0 of 2 done'), findsOneWidget);
    });

    testWidgets('hidden notes and their tasks never appear', (tester) async {
      final diary = await withTasks('Diary', ['Write about the trip']);
      notes.hide(diary.id);
      await withTasks('Groceries', ['Buy coffee beans']);
      await pumpPanel(tester);
      expect(find.text('Write about the trip'), findsNothing);
      expect(find.text('Buy coffee beans'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('menu-bar-tab-notes')));
      await settle(tester);
      expect(find.text('Diary'), findsNothing);
      expect(find.text('Groceries'), findsOneWidget);
    });

    testWidgets('a long list ends in All tasks, which opens the page', (
      tester,
    ) async {
      await withTasks('Errands', [for (var i = 1; i <= 9; i++) 'Errand $i']);
      await pumpPanel(tester);
      expect(find.text('Errand 6'), findsOneWidget);
      expect(find.text('Errand 7'), findsNothing);
      expect(find.text(' · 3 more'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('menu-bar-all-tasks')));
      expect(window, ['tasks']);
    });
  });

  group('the Notes tab', () {
    testWidgets('the Tasks note is not a row, pinned or recent (KAP-562)', (
      tester,
    ) async {
      final trip = notes.create(body: 'Trip to Goa');
      later();
      final home = await withTasks('Tasks', ['Call Arjun']);
      notes.togglePinned(home.id);
      await pumpPanel(tester);

      expect(find.byKey(ValueKey('menu-bar-note-${trip.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('menu-bar-note-${home.id}')), findsNothing);
      expect(find.text('Pinned'), findsNothing);
    });

    testWidgets('pinned first, then recent, and a click opens the note', (
      tester,
    ) async {
      final budget = notes.create(body: 'Home budget');
      later(const Duration(hours: 2));
      final trip = notes.create(body: 'Trip to Goa');
      later(const Duration(minutes: 5));
      notes.togglePinned(budget.id);
      await pumpPanel(tester);

      expect(find.text('Pinned'), findsOneWidget);
      expect(find.text('Recent'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Home budget')).dy,
        lessThan(tester.getTopLeft(find.text('Trip to Goa')).dy),
      );
      expect(find.text('5m'), findsOneWidget);
      await tester.tap(find.text('Trip to Goa'));
      expect(window, ['note ${trip.id}']);
    });

    testWidgets('the pointer moves the arrow keys\' row, so Return opens the '
        'row that is lit', (tester) async {
      final alpha = notes.create(body: 'Alpha note');
      later(const Duration(minutes: 5));
      notes.create(body: 'Beta note');
      await pumpPanel(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Alpha note')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(window, ['note ${alpha.id}']);
    });

    testWidgets("a pinned row's pin is the grey of a recent row's icon", (
      tester,
    ) async {
      final budget = notes.create(body: 'Home budget');
      later();
      final trip = notes.create(body: 'Trip to Goa');
      notes.togglePinned(budget.id);
      await pumpPanel(tester, brightness: Brightness.dark);

      KapyIcon iconOf(Note note) => tester.widget<KapyIcon>(
        find.descendant(
          of: find.byKey(ValueKey('menu-bar-note-${note.id}')),
          matching: find.byType(KapyIcon),
        ),
      );
      expect(iconOf(budget).icon, KapyIcons.pinOutlined);
      expect(iconOf(budget).color, iconOf(trip).color);
      expect(
        iconOf(trip).color,
        KapyTheme.dark().extension<CalcPalette>()!.textTertiary,
      );
    });

    testWidgets('the footer names the registered shortcut in plain text', (
      tester,
    ) async {
      await pumpPanel(tester);
      final footer = find.byKey(const ValueKey('menu-bar-open-app'));
      expect(
        find.descendant(of: footer, matching: find.byType(Keycap)),
        findsNothing,
      );
      // Shift+Option+Command+L, written in the order a Mac's menus use.
      expect(
        find.descendant(of: footer, matching: find.text('⌥⇧⌘L')),
        findsOneWidget,
      );
    });

    testWidgets('the footer follows a shortcut the user changed', (
      tester,
    ) async {
      shortcuts.update(
        ShortcutAction.openApp,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyJ,
          physicalKey: PhysicalKeyboardKey.keyJ,
          meta: true,
          control: true,
        ),
      );
      await pumpPanel(tester);
      final footer = find.byKey(const ValueKey('menu-bar-open-app'));
      expect(
        find.descendant(of: footer, matching: find.text('⌃⌘J')),
        findsOneWidget,
      );
      expect(find.text('⌥⇧⌘L'), findsNothing);
    });

    testWidgets('it names no shortcut another app holds', (tester) async {
      await pumpPanel(tester);
      expect(find.text('Open this from anywhere with'), findsOneWidget);
      expect(find.text('⌥⇧⌘L'), findsOneWidget);

      taken.add(ShortcutAction.openApp);
      await pumpPanel(tester, opening: 1);
      expect(find.byKey(const ValueKey('menu-bar-open-app')), findsOneWidget);
      expect(find.text('⌥⇧⌘L'), findsNothing);
      expect(find.text('Open this from anywhere with'), findsOneWidget);

      taken
        ..clear()
        ..add(ShortcutAction.openMenuBarPanel);
      await pumpPanel(tester, opening: 2);
      expect(find.byKey(const ValueKey('menu-bar-empty')), findsOneWidget);
      expect(find.text('Open this from anywhere with'), findsNothing);
      expect(find.text('⌥⇧⌘L'), findsOneWidget);
    });

    testWidgets('the footer opens the window and Find', (tester) async {
      await pumpPanel(tester);
      await tester.tap(find.byKey(const ValueKey('menu-bar-search')));
      await tester.tap(find.byKey(const ValueKey('menu-bar-open-app')));
      expect(window, ['find']);
      expect(
        find.text(
          ShortcutPrefs.defaultFor(ShortcutAction.openApp)!.keycapLabel,
        ),
        findsOneWidget,
      );
    });
  });

  group('as the board draws it', () {
    for (final brightness in Brightness.values) {
      final palette = _themed(brightness, null).extension<CalcPalette>()!;

      group(brightness.name, () {
        testWidgets('the panel is the canvas, with corners of 20 and no edge', (
          tester,
        ) async {
          await pumpPanel(tester, brightness: brightness);

          final panel =
              tester
                      .widget<Container>(
                        find.byKey(const ValueKey('menu-bar-panel')),
                      )
                      .decoration!
                  as BoxDecoration;
          expect(panel.color, palette.sidebarBackground);
          expect(panel.borderRadius, BorderRadius.circular(20));
          expect(panel.border, isNull);
        });

        testWidgets('the switch is a 336 by 32 track at the top, 12 in', (
          tester,
        ) async {
          await pumpPanel(tester, brightness: brightness);

          final panel = tester.getTopLeft(
            find.byKey(const ValueKey('menu-bar-panel')),
          );
          final track = find
              .ancestor(
                of: find.byKey(const ValueKey('menu-bar-tab-notes')),
                matching: find.byType(DecoratedBox),
              )
              .first;
          final rect = tester.getRect(track).shift(-panel);
          expect(rect, const Rect.fromLTWH(12, 10, 336, 32));
          final decoration =
              tester.widget<DecoratedBox>(track).decoration as BoxDecoration;
          expect(decoration.borderRadius, BorderRadius.circular(7));
        });

        testWidgets('the chosen segment is drawn from its own colour, '
            "not the track's", (tester) async {
          final apart = palette.copyWith(
            trackBackground: const Color(0xFF123456),
            segmentSelected: const Color(0xFF654321),
          );
          await pumpPanel(tester, brightness: brightness, palette: apart);

          Color? fill(Finder within, {required bool ancestor}) {
            final boxes = ancestor
                ? find.ancestor(of: within, matching: find.byType(DecoratedBox))
                : find.descendant(
                    of: within,
                    matching: find.byType(DecoratedBox),
                  );
            return (tester.widget<DecoratedBox>(boxes.first).decoration
                    as BoxDecoration)
                .color;
          }

          final notes = find.byKey(const ValueKey('menu-bar-tab-notes'));
          final tasks = find.byKey(const ValueKey('menu-bar-tab-tasks'));
          expect(fill(notes, ancestor: true), apart.trackBackground);
          expect(fill(notes, ancestor: false), apart.segmentSelected);
          expect(fill(tasks, ancestor: false), isNull);
        });

        testWidgets('the field is 38 high at 52, filled, with corners of 7 '
            'and no outline', (tester) async {
          await pumpPanel(tester, brightness: brightness);

          final panel = tester.getTopLeft(
            find.byKey(const ValueKey('menu-bar-panel')),
          );
          final box = find
              .ancestor(
                of: find.byKey(const ValueKey('menu-bar-field')),
                matching: find.byType(AnimatedContainer),
              )
              .first;
          expect(
            tester.getRect(box).shift(-panel),
            const Rect.fromLTWH(12, 52, 336, 38),
          );
          final decoration =
              tester
                      .widget<Container>(
                        find
                            .descendant(
                              of: box,
                              matching: find.byType(Container),
                            )
                            .first,
                      )
                      .decoration!
                  as BoxDecoration;
          expect(decoration.color, palette.cardBackground);
          expect(decoration.borderRadius, BorderRadius.circular(7));
          expect(decoration.border, isNull);
        });

        testWidgets('a focused field is ringed in the neutral focus edge', (
          tester,
        ) async {
          await pumpPanel(tester, brightness: brightness);
          await tester.tap(find.byKey(const ValueKey('menu-bar-field')));
          await settle(tester);

          final box = find
              .ancestor(
                of: find.byKey(const ValueKey('menu-bar-field')),
                matching: find.byType(AnimatedContainer),
              )
              .first;
          final decoration =
              tester.widget<AnimatedContainer>(box).decoration!
                  as BoxDecoration;
          expect(decoration.boxShadow, hasLength(1));
          expect(decoration.boxShadow!.single.color, palette.focusRing);
          expect(
            decoration.boxShadow!.single.spreadRadius,
            palette.focusEdge.width,
          );
        });

        testWidgets('both rules are a hairline of the page border, the first '
            'at 102', (tester) async {
          await pumpPanel(tester, brightness: brightness);
          tester.view.physicalSize = const Size(720, 1200);
          tester.view.devicePixelRatio = 2;
          await tester.pump();

          final rules = find.descendant(
            of: find.byKey(const ValueKey('menu-bar-panel')),
            matching: find.byType(Divider),
          );
          expect(rules, findsNWidgets(2));
          for (final rule in tester.widgetList<Divider>(rules)) {
            expect(rule.thickness, 0.5);
            expect(rule.height, 0.5);
            expect(rule.color, palette.pageBorder);
          }
          final panel = tester.getTopLeft(
            find.byKey(const ValueKey('menu-bar-panel')),
          );
          expect(tester.getTopLeft(rules.first).dy - panel.dy, 102);
        });

        testWidgets('a lit row is the card step, not the hover fill', (
          tester,
        ) async {
          final note = notes.create(body: 'Alpha note');
          await pumpPanel(tester, brightness: brightness);

          final row = find.byKey(ValueKey('menu-bar-note-${note.id}'));
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(row));
          await tester.pump();

          final fill =
              tester
                      .widget<Container>(
                        find
                            .descendant(
                              of: row,
                              matching: find.byType(Container),
                            )
                            .first,
                      )
                      .decoration!
                  as BoxDecoration;
          expect(fill.color, palette.cardBackground);
          expect(fill.color, isNot(palette.hover));
        });

        testWidgets('each list starts 13 under the rule, where the board '
            'puts it', (tester) async {
          notes.create(body: 'Alpha note');
          await pumpPanel(tester, brightness: brightness);

          final rule = find
              .descendant(
                of: find.byKey(const ValueKey('menu-bar-panel')),
                matching: find.byType(Divider),
              )
              .first;
          double below(String heading) =>
              tester.getTopLeft(find.text(heading)).dy -
              tester.getBottomLeft(rule).dy;
          expect(below('Recent'), closeTo(13, 0.01));

          await tester.tap(find.byKey(const ValueKey('menu-bar-tab-tasks')));
          await settle(tester);
          expect(below('Today'), closeTo(13, 0.01));
        });
      });
    }

    testWidgets('type follows the ladder: switch 13 at +0.1, keycaps 11.5, '
        'times +0.15, the footer 12.5 / 16', (tester) async {
      notes.create(body: 'Home budget');
      await pumpPanel(tester, brightness: Brightness.dark);

      TextStyle style(Finder text) => tester.widget<Text>(text.first).style!;
      final label = style(find.text('Notes'));
      expect(label.fontSize, 13);
      expect(label.letterSpacing, 0.1);
      final keys = style(find.text('⌘1'));
      expect(keys.fontSize, 11.5);
      expect(keys.height, 14 / 11.5);
      final time = style(find.text('1m'));
      expect(time.fontSize, 12);
      expect(time.letterSpacing, 0.15);
      final footer = style(find.text('Open Kapy Notes'));
      expect(footer.fontSize, 12.5);
      expect(footer.height, 16 / 12.5);
    });

    testWidgets('what is typed and its placeholder take no tracking', (
      tester,
    ) async {
      await pumpPanel(tester, brightness: Brightness.dark);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('menu-bar-field')),
      );
      expect(field.style!.letterSpacing, 0);
      expect(field.decoration!.hintStyle!.letterSpacing, 0);
    });
  });

  group('meetings', () {
    final call = Uri.parse('https://example.com/call');

    testWidgets('with nothing in the next 24 hours, the panel is as it was', (
      tester,
    ) async {
      final next = await meetingsOf([]);
      await pumpPanel(tester);
      expect(find.byKey(const ValueKey('menu-bar-meetings')), findsNothing);
      next.dispose();
    });

    testWidgets('one meeting stands above the tabs: its time, its name and '
        'Join', (tester) async {
      final next = await meetingsOf([
        meeting('Standup', DateTime(2026, 11, 18, 16), link: call),
      ]);
      await pumpPanel(tester);
      final block = find.byKey(const ValueKey('menu-bar-meetings'));
      expect(
        find.descendant(of: block, matching: find.text('Meetings today')),
        findsOneWidget,
      );
      expect(find.text('16:00'), findsOneWidget);
      expect(find.text('Standup'), findsOneWidget);
      expect(
        tester.getBottomLeft(block).dy,
        lessThan(tester.getTopLeft(find.text('Notes')).dy),
      );

      await tester.tap(find.byKey(const ValueKey('menu-bar-meeting-0-join')));
      await settle(tester);
      expect(joined, [call]);
      expect(window, isEmpty, reason: 'Join opens the call, not the window');

      await tester.tap(find.text('Standup'));
      await settle(tester);
      expect(window, ['show meeting Standup']);
      next.dispose();
    });

    testWidgets('one on now says Now; one with a place and no call shows the '
        'place, and no Join', (tester) async {
      final next = await meetingsOf([
        meeting(
          'Weekly design sync',
          DateTime(2026, 11, 18, 15, 30),
          link: call,
        ),
        meeting('Design review', DateTime(2026, 11, 18, 17), place: 'Room 2'),
      ]);
      await pumpPanel(tester);
      expect(find.text('Now'), findsOneWidget);
      expect(find.text('Room 2'), findsOneWidget);
      expect(find.byKey(const ValueKey('menu-bar-meeting-0-join')), findsOne);
      expect(
        find.byKey(const ValueKey('menu-bar-meeting-1-join')),
        findsNothing,
      );
      next.dispose();
    });

    testWidgets('past four, the rest are one row that opens the next of them', (
      tester,
    ) async {
      final next = await meetingsOf([
        for (var hour = 16; hour < 22; hour++)
          meeting('Meeting at $hour', DateTime(2026, 11, 18, hour)),
      ]);
      await pumpPanel(tester);
      expect(find.byKey(const ValueKey('menu-bar-meeting-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('menu-bar-meeting-4')), findsNothing);
      expect(find.text(' · 2 more'), findsOneWidget);
      await tester.tap(find.text('All meetings'));
      await settle(tester);
      expect(window, ['show meeting Meeting at 20']);
      next.dispose();
    });

    testWidgets('tomorrow morning\'s meetings are headed tomorrow', (
      tester,
    ) async {
      final next = await meetingsOf([
        meeting('Late call', DateTime(2026, 11, 18, 21)),
        meeting('Standup', DateTime(2026, 11, 19, 9, 30), link: call),
      ]);
      await pumpPanel(tester);
      expect(find.text('Meetings today'), findsOneWidget);
      expect(find.text('Meetings tomorrow'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Meetings tomorrow')).dy,
        greaterThan(tester.getTopLeft(find.text('Late call')).dy),
      );
      next.dispose();
    });

    testWidgets('a very long name is cut on one line, and Join stays whole', (
      tester,
    ) async {
      final next = await meetingsOf([
        meeting(
          'Quarterly planning with the whole design team and friends',
          DateTime(2026, 11, 18, 16),
          link: call,
        ),
      ]);
      await pumpPanel(tester);
      final name = find.textContaining('Quarterly planning');
      expect(tester.getSize(name).height, lessThan(20));
      expect(find.text('Join'), findsOneWidget);
      expect(
        tester
            .getTopRight(find.byKey(const ValueKey('menu-bar-meeting-0-join')))
            .dx,
        lessThanOrEqualTo(360 - 6 - 8),
      );
      next.dispose();
    });
  });

  group('goldens', () {
    Future<void> golden(
      WidgetTester tester,
      String name, {
      bool atRest = true,
    }) async {
      if (atRest) {
        FocusManager.instance.primaryFocus?.unfocus();
        await settle(tester);
      }
      await expectLater(
        find.byKey(const ValueKey('menu-bar-panel')),
        matchesGoldenFile('goldens/menu_bar_panel_$name.png'),
      );
    }

    Future<void> seedTasks() async {
      await withTasks('Freelance', ['Send the March invoice']);
      await withTasks('Trip to Goa', ['Renew passport before the trip']);
      await withTasks('Home budget', ['Pay the electricity bill']);
      await withTasks('Team offsite', ['Draft the Q1 hiring plan']);
      await withTasks('Groceries', ['Buy coffee beans']);
      await withTasks('Tasks', ['Return the library books']);
      final budget = notes.notes.firstWhere((n) => n.title == 'Home budget');
      notes.updateBody(budget.id, '${budget.body}\n☐ Book the car service');
      await withTasks('Errands', [
        'Collect the dry cleaning',
        'Water the plants',
      ]);
    }

    testWidgets('Tasks, light, one just checked', (tester) async {
      prefs.menuBarOpensTasks = true;
      await seedTasks();
      await tasks.reconcileNow();
      tasks.doNow(
        tasks.read().open.firstWhere(
          (item) => item.words == 'Send the March invoice',
        ),
      );
      await pumpPanel(tester);
      final bill = tasks.read().open.firstWhere(
        (item) => item.words == 'Pay the electricity bill',
      );
      await tester.tap(find.byKey(ValueKey('menu-bar-check-${bill.id}')));
      await settle(tester);
      await golden(tester, 'tasks_light');
    });

    testWidgets('Tasks capture in use, light', (tester) async {
      prefs.menuBarOpensTasks = true;
      await seedTasks();
      await tasks.reconcileNow();
      tasks.doNow(
        tasks.read().open.firstWhere(
          (item) => item.words == 'Send the March invoice',
        ),
      );
      controller.taskNoteId = notes.notes
          .firstWhere((n) => n.title == 'Home budget')
          .id;
      await pumpPanel(tester);
      await type(tester, 'Call the bank about the card');
      await golden(tester, 'capture_light', atRest: false);
    });

    testWidgets('Notes, dark', (tester) async {
      for (final title in [
        'Freelance',
        'Q4 planning',
        'Groceries',
        'Team offsite',
      ]) {
        notes.create(body: title);
        later(const Duration(hours: 20));
      }
      final reading = notes.create(body: 'Reading list');
      later(const Duration(hours: 3));
      final budget = notes.create(body: 'Home budget');
      later(const Duration(minutes: 30));
      notes.create(body: 'Trip to Goa');
      later(const Duration(minutes: 5));
      notes.togglePinned(budget.id);
      notes.togglePinned(reading.id);
      await pumpPanel(tester, brightness: Brightness.dark);
      await golden(tester, 'notes_dark');
    });

    testWidgets('empty, first run, dark', (tester) async {
      await pumpPanel(tester, brightness: Brightness.dark);
      await golden(tester, 'empty_dark');
    });

    final call = Uri.parse('https://example.com/call');

    testWidgets('four meetings over Tasks, light', (tester) async {
      prefs.menuBarOpensTasks = true;
      await seedTasks();
      await tasks.reconcileNow();
      final next = await meetingsOf([
        meeting(
          'Weekly design sync',
          DateTime(2026, 11, 18, 15, 30),
          link: call,
        ),
        meeting(
          'Pricing review with Arjun',
          DateTime(2026, 11, 18, 17),
          link: call,
        ),
        meeting(
          'Design review',
          DateTime(2026, 11, 18, 18, 30),
          place: 'Room 2',
        ),
        meeting(
          'Dinner with Priya',
          DateTime(2026, 11, 18, 20),
          place: 'Olive Bistro',
        ),
      ]);
      await pumpPanel(tester);
      await golden(tester, 'meetings_light');
      next.dispose();
    });

    testWidgets('one tomorrow morning over Notes, dark', (tester) async {
      for (final title in ['Freelance', 'Groceries', 'Trip to Goa']) {
        notes.create(body: title);
        later(const Duration(hours: 2));
      }
      final next = await meetingsOf([
        meeting('Standup', DateTime(2026, 11, 19, 9, 30), link: call),
      ]);
      await pumpPanel(tester, brightness: Brightness.dark);
      await golden(tester, 'meetings_tomorrow_dark');
      next.dispose();
    });
  });

  group('the window behind it', () {
    const channel = MethodChannel('test/menubar_panel_window');
    late List<String> calls;
    late bool windowShown;
    late MenuBarPanelController panel;

    setUp(() {
      calls = [];
      windowShown = false;
      panel = MenuBarPanelController(channel: channel)
        ..windowShown = () async => windowShown;
      addTearDown(panel.dispose);
    });

    void answer(WidgetTester tester) => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final drawn = find
              .text('the window')
              .hitTestable()
              .evaluate()
              .isNotEmpty;
          calls.add(switch (call.method) {
            'hide' => 'hide${drawn ? ' over the window drawn' : ''}',
            _ => '${call.method}${panel.quietsWindow ? ' quiet' : ''}',
          });
          return switch (call.method) {
            'isSupported' => true,
            'isControlPressed' => false,
            'show' => tester.view.viewId,
            _ => null,
          };
        });

    Future<void> open(WidgetTester tester) async {
      final opened = panel.open();
      await tester.pump();
      await tester.pump();
      expect(await opened, isTrue);
    }

    Future<void> drawn(WidgetTester tester, Future<void> done) async {
      await tester.pump();
      await done;
    }

    testWidgets('draws nothing while the panel is open over it hidden, and '
        'draws again before the panel goes', (tester) async {
      answer(tester);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: WindowBehindPanel(
            controller: panel,
            child: const Text('the window'),
          ),
        ),
      );
      expect(find.text('the window').hitTestable(), findsOneWidget);

      await open(tester);
      expect(panel.quietsWindow, isTrue);
      expect(calls, contains('reveal quiet'));
      await tester.pump();
      expect(find.text('the window').hitTestable(), findsNothing);
      expect(find.text('the window', skipOffstage: false), findsOneWidget);

      await drawn(tester, panel.close());
      expect(panel.quietsWindow, isFalse);
      expect(calls.last, 'hide over the window drawn');
      expect(find.text('the window').hitTestable(), findsOneWidget);
    });

    testWidgets('leaves a window on screen as it is', (tester) async {
      answer(tester);
      windowShown = true;
      await open(tester);
      expect(panel.isOpen, isTrue);
      expect(panel.quietsWindow, isFalse);
      await panel.close();
      expect(calls, containsAllInOrder(['show', 'reveal', 'hide']));
    });

    testWidgets('wakes the window brought back while the panel is open', (
      tester,
    ) async {
      answer(tester);
      await open(tester);
      expect(panel.quietsWindow, isTrue);
      await drawn(tester, panel.wakeWindow());
      expect(panel.quietsWindow, isFalse);
      expect(panel.isOpen, isTrue, reason: 'the panel stays');
    });

    testWidgets('wakes it when a click elsewhere closed the panel', (
      tester,
    ) async {
      answer(tester);
      await open(tester);
      expect(panel.quietsWindow, isTrue);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('dismissed')),
        (_) {},
      );
      expect(panel.isOpen, isFalse);
      expect(panel.quietsWindow, isFalse);

      windowShown = true;
      await open(tester);
      expect(panel.quietsWindow, isFalse, reason: 'asked again each time');
    });

    testWidgets('a showing that failed leaves the window drawing', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        return switch (call.method) {
          'isSupported' => true,
          'show' => 99,
          _ => null,
        };
      });
      final opened = panel.open();
      await tester.pump(MenuBarPanelController.firstShowTimeout);
      expect(await opened, isFalse);
      expect(panel.quietsWindow, isFalse);
      await panel.wakeWindow();
      expect(panel.quietsWindow, isFalse);
    });
  });

  group('a panel the engine is slow to show', () {
    const channel = MethodChannel('test/menubar_panel_slow');
    late List<String> calls;
    late bool slow;
    late MenuBarPanelController panel;

    setUp(() {
      calls = [];
      slow = true;
      panel = MenuBarPanelController(channel: channel);
      addTearDown(panel.dispose);
    });

    void answer(WidgetTester tester) => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'isSupported' => true,
            'isControlPressed' => false,
            // A view the engine never delivers, or the one it already has.
            'show' => slow ? 99 : tester.view.viewId,
            _ => null,
          };
        });

    Future<bool> slowClick(WidgetTester tester) async {
      calls.clear();
      final clicked = panel.click();
      await tester.pump(MenuBarPanelController.firstShowTimeout);
      return clicked;
    }

    testWidgets('the first showing has longer to draw than the ones after', (
      tester,
    ) async {
      answer(tester);
      var answered = false;
      unawaited(panel.click().then((_) => answered = true));
      await tester.pump(MenuBarPanelController.showTimeout);
      expect(answered, isFalse, reason: 'the first still has time');
      await tester.pump(
        MenuBarPanelController.firstShowTimeout -
            MenuBarPanelController.showTimeout,
      );
      expect(answered, isTrue);
      expect(panel.lastMiss, PanelMiss.noView);

      answered = false;
      unawaited(panel.click().then((_) => answered = true));
      await tester.pump(MenuBarPanelController.showTimeout);
      expect(answered, isTrue, reason: 'the next has the usual time');
      expect(panel.lastMiss, PanelMiss.noView);
    });

    testWidgets(
      'a refused show leaves the next one the first showing\'s time',
      (tester) async {
        int? shows;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            return switch (call.method) {
              'isSupported' => true,
              'isControlPressed' => false,
              'show' => shows,
              _ => null,
            };
          },
        );
        expect(await panel.click(), isFalse);
        expect(panel.lastMiss, PanelMiss.refused);

        shows = 99;
        var answered = false;
        unawaited(panel.click().then((_) => answered = true));
        await tester.pump(MenuBarPanelController.showTimeout);
        expect(answered, isFalse, reason: 'the refused show made no view');
        await tester.pump(
          MenuBarPanelController.firstShowTimeout -
              MenuBarPanelController.showTimeout,
        );
        expect(answered, isTrue);
        expect(panel.lastMiss, PanelMiss.noView);
      },
    );

    testWidgets('gives that click the menu, and the next one the panel', (
      tester,
    ) async {
      answer(tester);
      expect(await slowClick(tester), isFalse, reason: 'the menu, this once');
      expect(calls, containsAllInOrder(['show', 'hide']));
      expect(calls, isNot(contains('reveal')));
      expect(panel.isOpen, isFalse);
      expect(panel.lastMiss, PanelMiss.noView);

      slow = false;
      calls.clear();
      final clicked = panel.click();
      await tester.pump();
      await tester.pump();
      expect(await clicked, isTrue);
      expect(panel.isOpen, isTrue);
      expect(panel.lastMiss, isNull);
      expect(calls, containsAllInOrder(['show', 'reveal']));
      await panel.close();

      // The good showing started the count over: two slow ones in a row
      // still leave the third click trying the panel.
      slow = true;
      expect(await slowClick(tester), isFalse);
      expect(await slowClick(tester), isFalse);
      expect(await slowClick(tester), isFalse);
      expect(calls, contains('show'));
    });

    testWidgets('keeps the menu for the session after three in a row', (
      tester,
    ) async {
      answer(tester);
      for (var i = 0; i < MenuBarPanelController.maxFailedShows; i++) {
        expect(await slowClick(tester), isFalse);
        expect(calls, containsAllInOrder(['show', 'hide']));
      }
      calls.clear();
      expect(await panel.click(), isFalse);
      expect(calls, isEmpty, reason: 'straight to the menu');
      expect(panel.lastMiss, PanelMiss.unsupported);
    });

    testWidgets('says which step a missed showing stopped at', (tester) async {
      var control = false;
      int? shows = tester.view.viewId;
      final revealed = Completer<void>();
      var revealing = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        switch (call.method) {
          case 'isSupported':
            return true;
          case 'isControlPressed':
            return control;
          case 'show':
            return shows;
          case 'reveal' when !revealing:
            await revealed.future;
        }
        return null;
      });

      control = true;
      expect(await panel.click(), isFalse);
      expect(panel.lastMiss, PanelMiss.controlHeld);
      expect(calls, isNot(contains('show')));

      control = false;
      shows = null;
      expect(await panel.click(), isFalse);
      expect(panel.lastMiss, PanelMiss.refused);

      // Time runs out before the engine draws a frame.
      shows = tester.view.viewId;
      expect(await slowClick(tester), isFalse);
      expect(panel.lastMiss, PanelMiss.noFrame);
      expect(calls, isNot(contains('reveal')));

      // Drawn, but the native side never answers the reveal.
      revealing = false;
      calls.clear();
      final clicked = panel.click();
      await tester.pump();
      await tester.pump();
      expect(calls, contains('reveal'));
      await tester.pump(MenuBarPanelController.showTimeout);
      expect(await clicked, isFalse);
      expect(panel.lastMiss, PanelMiss.notRevealed);
      revealed.complete();

      // The next one's view never arrives, whatever step the last reached.
      shows = 99;
      expect(await slowClick(tester), isFalse);
      expect(panel.lastMiss, PanelMiss.noView);
    });
  });
}

/// A recorder with no microphone behind it, which only remembers its file.
/// A second view on the test's window, as the panel is on the app's engine.
class _PanelView extends TestFlutterView {
  _PanelView(FlutterView view)
    : super(
        view: view,
        platformDispatcher: view.platformDispatcher as TestPlatformDispatcher,
        display: view.display as TestDisplay,
      );

  /// The density of the screen the panel is on, when it isn't the window's.
  double? ratio;

  @override
  int get viewId => 7;

  @override
  double get devicePixelRatio => ratio ?? super.devicePixelRatio;

  @override
  void render(Scene scene, {Size? size}) {}

  @override
  void updateSemantics(SemanticsUpdate update) {}
}

/// A panel the engine has shown in [shown].
class _ShownPanel extends MenuBarPanelController {
  _ShownPanel(this.shown) : super(channel: const MethodChannel('test/shown'));

  final FlutterView shown;

  @override
  FlutterView get view => shown;

  @override
  bool get isOpen => true;
}

class _SilentRecorder implements VoiceRecorderBackend {
  bool permitted = true;
  bool microphone = true;
  String? startedAt;

  final _amplitude = StreamController<double>.broadcast();
  final _paused = StreamController<bool>.broadcast();

  @override
  Future<bool> hasPermission() async => permitted;

  @override
  Future<bool> hasMicrophone() async => microphone;

  @override
  Future<void> start(String path) async => startedAt = path;

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<String?> stop() async => startedAt;

  @override
  Future<void> cancel() async {}

  @override
  Stream<double> get amplitude => _amplitude.stream;

  @override
  Stream<bool> get paused => _paused.stream;

  @override
  Future<void> dispose() async {
    await _amplitude.close();
    await _paused.close();
  }
}
