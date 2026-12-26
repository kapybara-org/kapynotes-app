// The menu bar panel on a real engine: a second Flutter view in a native
// panel, which flutter test cannot host. The stores are in memory, so nothing
// is read from or written to the app's own files and sync is never built.
//
//   flutter build macos --profile -t integration_test/menu_bar_panel_test.dart \
//     --dart-define=KAPYNOTES_SYNC=false
//   open -g --stdout out.txt "build/macos/Build/Products/Profile/Kapy Notes.app"
//
// By default the panel opens through the icon's channel without becoming key,
// so nothing on the Mac loses focus: each opening is timed (MENUBAR_OPEN_MS)
// and capture, the tabs and checking are driven with synthetic events.
//
// With --dart-define=MENUBAR_DRIVEN=true it instead puts the real icon in
// the menu bar and waits, at most 60 s, for an outside driver to work it
// through accessibility, then prints what happened (MENUBAR_DRIVEN). The
// driver, integration_test/menu_bar_icon_press.swift, presses the icon as
// VoiceOver does, checks that the panel opens and that a second press closes
// it, and ends the wait by creating menubar-driven-done in the app's temp
// directory. The panel never becomes key, so nothing on the Mac loses focus.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/ui/calendars_pane.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';
import 'package:kapy_notes/core/app_tray.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/menu_bar_panel.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/menu_bar_panel.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/calendar/calendar_fakes.dart';
import 'offline_binding.dart';

const _driven = bool.fromEnvironment('MENUBAR_DRIVEN');

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'menu-bar-panel-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

typedef _Panel = ({
  NotesStore notes,
  TasksController tasks,
  LayoutPrefs prefs,
  MenuBarPanelController controller,
  List<String> opened,
});

/// The panel as the app wires it, on in-memory stores, with the main window
/// hidden so that nothing but the panel is ever on screen: listing [meetings]
/// when given, with [window] drawn in the main window for when it shows.
Future<_Panel> _pumpPanel(
  WidgetTester tester, {
  required bool takesKey,
  NextMeetings? meetings,
  Widget window = const SizedBox.shrink(),
}) async {
  await windowManager.ensureInitialized();
  await windowManager.hide();

  final store = _MemoryStore();
  final notes = NotesStore(store);
  await notes.load();
  final library = TaskLibrary(
    notes: notes,
    store: store,
    storage: MemoryDocStorage(),
  );
  await library.load();
  final tasks = TasksController(
    notes: notes,
    library: library,
    canEdit: (_) => true,
  );
  final prefs = LayoutPrefs(store)..load();
  final shortcuts = ShortcutPrefs(store)..load();
  final controller = MenuBarPanelController(takesKey: takesKey);
  final opened = <String>[];
  addTearDown(() async {
    await controller.close();
    controller.dispose();
    tasks.dispose();
    library.dispose();
  });

  expect(await controller.isSupported, isTrue);

  await tester.pumpWidget(
    ViewAnchor(
      view: MenuBarPanelView(
        controller: controller,
        look: ({ratio}) => (
          light: KapyTheme.light(ratio: ratio),
          dark: KapyTheme.dark(ratio: ratio),
          mode: prefs.appearance.themeMode,
        ),
        lookChanges: prefs.appearanceListenable,
        panel: (context) => MenuBarPanel(
          controller: controller,
          notes: notes,
          tasks: tasks,
          prefs: prefs,
          shortcuts: shortcuts,
          canEdit: (_) => true,
          inWindow: (act) async => act((
            openNote: (id) => opened.add('note $id'),
            openNewNote: (id) => opened.add('new note $id'),
            openTasks: () => opened.add('tasks'),
            openTask: (id) => opened.add('task $id'),
            openMeeting: (id) => opened.add('meeting $id'),
            showMeeting: (event) => opened.add('show meeting ${event.title}'),
            find: () => opened.add('find'),
            newTask: () => opened.add('new task'),
            openSettings: () => opened.add('settings'),
            openKeepRunning: () => opened.add('keep running'),
            explainNoteLimit: () => opened.add('limit'),
          )),
          isTaken: (_) => false,
          meetings: meetings,
          openLink: (link) async {
            opened.add('link $link');
            return true;
          },
          now: notes.now,
        ),
      ),
      child: window,
    ),
  );
  return (
    notes: notes,
    tasks: tasks,
    prefs: prefs,
    controller: controller,
    opened: opened,
  );
}

/// Types into the panel's field. A live binding has no test text input, so
/// the words go straight into the draft the field edits.
Future<void> write(
  WidgetTester tester,
  TextEditingController draft,
  String words,
) async {
  await tester.tap(find.byKey(const ValueKey('menu-bar-field')));
  draft.value = TextEditingValue(
    text: words,
    selection: TextSelection.collapsed(offset: words.length),
  );
  await tester.pumpAndSettle();
}

/// Return as the Mac sends it. A profile build strips the key names that
/// sendKeyEvent finds the physical key by, so it is named here.
Future<void> pressReturn(WidgetTester tester) async {
  for (final down in [true, false]) {
    await (down ? tester.sendKeyDownEvent : tester.sendKeyUpEvent)(
      LogicalKeyboardKey.enter,
      platform: 'macos',
      physicalKey: PhysicalKeyboardKey.enter,
    );
  }
}

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the menu bar panel opens, captures and checks in place', (
    tester,
  ) async {
    final (:notes, :tasks, :prefs, :controller, :opened) = await _pumpPanel(
      tester,
      takesKey: false,
    );

    // From the icon's click to the panel shown with its first frame drawn.
    final times = <int>[];
    String ms(int us) => (us / 1000).toStringAsFixed(1);
    for (var i = 0; i < 21; i++) {
      final watch = Stopwatch()..start();
      final shown = await controller.click();
      times.add(watch.elapsedMicroseconds);
      expect(
        shown,
        isTrue,
        reason:
            'opening $i: ${controller.lastMiss?.name} after '
            '${ms(times.last)} ms',
      );
      expect(controller.isOpen, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await controller.close();
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    final warm = times.skip(1).toList()..sort();
    stdout.writeln(
      'MENUBAR_OPEN_MS cold=${ms(times.first)} '
      'median=${ms(warm[warm.length ~/ 2])} max=${ms(warm.last)} '
      'n=${warm.length}',
    );

    await controller.open();
    await tester.pumpAndSettle();
    final view = controller.view!;
    expect(view.physicalSize.width / view.devicePixelRatio, 360);
    expect(find.text('Write a note…'), findsOneWidget);

    await write(tester, controller.noteDraft, 'Integration note');
    await pressReturn(tester);
    await tester.pumpAndSettle();
    expect(notes.notes.single.title, 'Integration note');
    expect(find.text('Saved to Notes'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('menu-bar-tab-tasks')));
    await tester.pumpAndSettle();
    expect(prefs.menuBarOpensTasks, isTrue);
    expect(find.text('Add a task…'), findsOneWidget);

    await write(tester, controller.taskDraft, 'Water the plants');
    await pressReturn(tester);
    await tasks.reconcileNow();
    await tester.pumpAndSettle();
    final task = tasks.read().open.singleWhere(
      (item) => item.words == 'Water the plants',
    );

    await tester.tap(find.byKey(ValueKey('menu-bar-check-${task.id}')));
    await tasks.reconcileNow();
    await tester.pumpAndSettle();
    expect(tasks.read().open.where((item) => item.id == task.id), isEmpty);
    expect(
      find.byKey(ValueKey('menu-bar-task-${task.id}')),
      findsOneWidget,
      reason: 'a checked row stays until the panel closes',
    );
    expect(opened, isEmpty, reason: 'nothing asked for the window');

    // Whether ⇧⌥⌘Space is free on this Mac, registered the way the app does.
    final shortcut = ShortcutPrefs.defaultFor(ShortcutAction.openMenuBarPanel)!;
    final hotKey = HotKey(
      identifier: 'kapynotes.openMenuBarPanel',
      key: shortcut.physicalKey,
      modifiers: [
        if (shortcut.alt) HotKeyModifier.alt,
        if (shortcut.control) HotKeyModifier.control,
        if (shortcut.meta) HotKeyModifier.meta,
        if (shortcut.shift) HotKeyModifier.shift,
      ],
      scope: HotKeyScope.system,
    );
    try {
      await hotKeyManager.register(hotKey, keyDownHandler: (_) {});
      stdout.writeln('MENUBAR_HOTKEY registered');
    } catch (error) {
      stdout.writeln('MENUBAR_HOTKEY taken: $error');
    } finally {
      await hotKeyManager.unregisterAll();
    }
  }, skip: _driven);

  testWidgets('the countdown stands beside the icon, cut to fit, read by '
      'VoiceOver, and clicks on its text still reach the icon', (tester) async {
    final (:notes, :tasks, :prefs, :controller, :opened) = await _pumpPanel(
      tester,
      takesKey: false,
    );
    final tray = AppTray(
      onOpen: () => opened.add('open'),
      onNewNote: () => opened.add('new note'),
      onNewTask: () => opened.add('new task'),
      onSettings: () => opened.add('settings'),
      onQuit: () => opened.add('quit'),
      onClick: controller.click,
    );
    addTearDown(tray.dispose);
    await tray.setVisible(true);
    const icon = MethodChannel('kapynotes/menubar_icon');
    Future<Map<String, Object?>> shown(MeetingCountdown? countdown) async {
      await tray.setMeetings((
        countdown: countdown,
        rows: const [],
        join: null,
      ));
      await Future<void>.delayed(const Duration(seconds: 1));
      final shown = await icon.invokeMapMethod<String, Object?>('shown');
      stdout.writeln('MENUBAR_COUNTDOWN $shown');
      return shown!;
    }

    var now = await shown((
      name: 'Standup',
      count: 1,
      when: 'in 12m',
      at: 'in 12 min',
      now: false,
    ));
    expect(now['title'], 'Standup · in 12m');
    expect(now['label'], 'Kapy Notes, Standup, in 12 minutes');
    expect(now['covered'], isTrue);

    now = await shown((
      name: 'Quarterly planning with the whole design team and friends',
      count: 1,
      when: 'in 12m',
      at: 'in 12 min',
      now: false,
    ));
    expect(now['title'], allOf(contains('…'), endsWith(' · in 12m')));
    expect(now['width'] as double, lessThanOrEqualTo(164.5));
    expect(now['covered'], isTrue);

    now = await shown((
      name: null,
      count: 2,
      when: '9:30',
      at: '9:30',
      now: false,
    ));
    expect(now['title'], '2 meetings · 9:30');

    now = await shown(null);
    expect(now['title'], '');
    expect(now['label'], 'Kapy Notes');
    expect(now['covered'], isTrue);
  }, skip: _driven);

  testWidgets('made-up meetings as a person sees them: the countdown going '
      'down, the panel with Join, only the time, and the icon alone', (
    tester,
  ) async {
    var clock = DateTime(2027, 1, 8, 8, 20);
    final work = const CalendarInfo(
      kind: CalendarKind.apple,
      accountId: deviceAccountId,
      id: 'work',
      name: 'Work',
      color: Color(0xFF6D88BE),
      group: 'iCloud',
    );
    CalendarEvent meeting(
      String title,
      int hour,
      int minute, {
      Duration length = const Duration(minutes: 30),
      String? place,
      Uri? call,
    }) {
      final start = DateTime(2027, 1, 8, hour, minute);
      return CalendarEvent(
        kind: work.kind,
        accountId: work.accountId,
        calendarId: work.id,
        eventId: title,
        title: title,
        start: start,
        end: start.add(length),
        location: place,
        videoLink: call,
        response: CalendarResponse.accepted,
      );
    }

    final device = FakeDeviceCalendar(access: PermissionState.allowed)
      ..list = [work]
      ..all = [
        meeting(
          'Design review',
          10,
          30,
          call: Uri.parse('https://meet.example.com/design-review'),
        ),
        meeting(
          'Pricing review with Arjun',
          14,
          0,
          call: Uri.parse('https://meet.example.com/pricing'),
        ),
        meeting(
          'Team lunch',
          12,
          30,
          length: const Duration(hours: 1),
          place: 'Café Lisboa',
        ),
        meeting(
          'Dinner with Maya',
          19,
          30,
          length: const Duration(hours: 2),
          place: 'Taberna',
        ),
      ];
    final source = fakeSource(keychain: MemorySecureStore(), device: device);
    final calendarPrefs = source.prefs..deviceCalendarsOn = true;
    final meetings = NextMeetings(
      read: source.readMeetings,
      isOn: () => calendarPrefs.menuBarMeetings != MenuBarMeetings.off,
      switchChanges: calendarPrefs,
      now: () => clock,
    );
    addTearDown(meetings.dispose);

    final store = MemoryLocalStore();
    final layoutPrefs = LayoutPrefs(store)..load();
    final (:notes, :tasks, :prefs, :controller, :opened) = await _pumpPanel(
      tester,
      takesKey: false,
      meetings: meetings,
      window: CalendarScope(
        source: source,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KapyTheme.light(),
          home: Scaffold(
            body: SettingsDialog(
              layoutPrefs: layoutPrefs..keepRunningInBackground = true,
              shortcuts: ShortcutPrefs(store)..load(),
              rates: RatesRepository(store),
              notes: NotesStore(store),
              section: SettingsSection.calendars,
            ),
          ),
        ),
      ),
    );
    final integration = DesktopIntegration(
      layoutPrefs: prefs,
      panel: controller,
      openLink: (link) async {
        opened.add('link $link');
        return true;
      },
    );
    addTearDown(integration.dispose);
    integration.showMeetings(meetings, calendarPrefs);
    prefs.keepRunningInBackground = true;
    await Future<void>.delayed(const Duration(seconds: 1));
    await meetings.start();

    const icon = MethodChannel('kapynotes/menubar_icon');
    Future<Map<String, Object?>> scene(String name, {double hold = 2}) async {
      await tester.pumpAndSettle();
      await Future<void>.delayed(Duration(milliseconds: (hold * 1000).round()));
      final shown = (await icon.invokeMapMethod<String, Object?>('shown'))!;
      stdout.writeln(
        'MENUBAR_FILM $name at=${DateTime.now().millisecondsSinceEpoch} '
        '$shown',
      );
      return shown;
    }

    Future<void> at(int hour, int minute) async {
      clock = DateTime(2027, 1, 8, hour, minute);
      await meetings.refresh();
    }

    await tester.pumpAndSettle();
    expect(integration.showsTrayIcon, isTrue);
    var shown = await scene('far');
    expect(shown['title'], 'Design review · in 2h 10m');
    expect(shown['width'] as double, lessThanOrEqualTo(164.5));

    await at(10, 18);
    shown = await scene('twelve');
    expect(shown['title'], 'Design review · in 12m');
    await at(10, 28);
    shown = await scene('two');
    expect(shown['title'], 'Design review · in 2m');
    await at(10, 29);
    shown = await scene('one', hold: 1.5);
    expect(shown['title'], 'Design review · in 1m');
    expect(shown['label'], 'Kapy Notes, Design review, in 1 minute');

    expect(await controller.open(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu-bar-meetings')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('menu-bar-meeting-0-join')),
      findsOneWidget,
    );
    await scene('panel', hold: 4);
    await controller.close();

    await at(10, 30);
    shown = await scene('now');
    expect(shown['title'], 'Design review · now');

    await at(13, 48);
    shown = await scene('long name');
    expect(shown['title'], endsWith(' · in 12m'));

    await windowManager.setSize(const Size(760, 620));
    await windowManager.setAlignment(Alignment.topRight);
    await windowManager.show();
    await tester.pumpAndSettle();
    await scene('settings', hold: 1.5);
    await tester.tap(find.byKey(const ValueKey('calendars-menu-bar-button')));
    await tester.pumpAndSettle();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await tester.tap(find.byKey(const ValueKey('calendars-menu-bar-timeOnly')));
    shown = await scene('only the time', hold: 2.5);
    expect(calendarPrefs.menuBarMeetings, MenuBarMeetings.timeOnly);
    expect(shown['title'], 'in 12m');
    await windowManager.hide();

    await at(21, 45);
    shown = await scene('nothing coming', hold: 3);
    expect(shown['title'], '');
    expect(opened, isEmpty, reason: 'nothing asked for the window');
  }, skip: _driven);

  testWidgets('the menu bar icon answers an outside driver', (tester) async {
    final (:notes, :tasks, :prefs, :controller, :opened) = await _pumpPanel(
      tester,
      takesKey: false,
    );
    final tray = AppTray(
      onOpen: () => opened.add('open'),
      onNewNote: () => opened.add('new note'),
      onNewTask: () => opened.add('new task'),
      onSettings: () => opened.add('settings'),
      onQuit: () => opened.add('quit'),
      onClick: controller.click,
    );
    addTearDown(tray.dispose);
    await tray.setVisible(true);
    stdout.writeln('MENUBAR_DRIVEN ready');

    final done = File('${Directory.systemTemp.path}/menubar-driven-done');
    final until = DateTime.now().add(const Duration(seconds: 60));
    while (!done.existsSync() && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    await tasks.reconcileNow();
    stdout.writeln(
      'MENUBAR_DRIVEN openings=${controller.openings} '
      'open=${controller.isOpen} '
      'notes=${notes.notes.map((note) => note.title).toList()} '
      'tasks=${tasks.read().open.map((item) => item.words).toList()} '
      'tasksTab=${prefs.menuBarOpensTasks} window=$opened',
    );
  }, skip: !_driven);
}
