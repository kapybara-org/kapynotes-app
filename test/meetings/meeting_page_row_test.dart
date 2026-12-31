import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/home_page.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../calendar/calendar_fakes.dart';
import '../fake_kapy_ai.dart';
import '../test_fonts.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'zoom.exe', name: 'Zoom Meetings');
const _panel = MethodChannel('kapynotes/meeting_control');
const _desktop = ['window_manager', 'tray_manager', 'kapynotes/menubar_panel'];

class _Audio extends FakeMeetingAudio implements PlatformMeetingAudio {
  @override
  Future<bool> microphoneRefused() async => false;

  @override
  Future<Uint8List?> appIcon(String bundleId) async => null;
}

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;

  @override
  Future<String?> getTemporaryPath() async => root.path;
}

/// Hidden Notes that open without asking.
class _OpenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

/// The recording at the top of the page, for a call no note shows: the real
/// app, its recorder and control, and [FakeMeetingAudio] for the sound.
void main() {
  setUpAll(loadTestFonts);

  late Directory root;
  late MemoryLocalStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;
  late ShortcutPrefs shortcuts;
  late NoteDayStore days;

  // The control's own window never comes here, and a recording nothing
  // shows stops after [MeetingControlPanel.showTimeout]: each test keeps its
  // recording well inside that, in the test's time.
  setUp(() async {
    root = await Directory.systemTemp.createTemp('meeting-page-row');
    PathProviderPlatform.instance = _Paths(root);
    store = MemoryLocalStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
    days = NoteDayStore(store);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    MeetingPrefs(store).start = MeetingStart.record;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _panel,
      (call) async => switch (call.method) {
        'isSupported' => true,
        'show' => 99,
        _ => null,
      },
    );
    for (final name in _desktop) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method.startsWith('is') ? false : null,
      );
    }
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_panel, null);
    for (final name in _desktop) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<void> until(WidgetTester tester, bool Function() done) async {
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('timed out');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<_Audio> launch(
    WidgetTester tester, {
    required TargetPlatform platform,
    Size size = const Size(1100, 760),
    bool tasks = false,
    bool dark = false,
    HiddenNotesGate? hiddenNotesGate,
    KapyAi? kapyAi,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await notes.load();
    prefs.load();
    if (dark) prefs.appearance = AppearanceMode.dark;
    shortcuts.load();
    TaskLibrary? library;
    if (tasks) {
      library = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
      );
      await tester.runAsync(library.load);
    }
    final audio = _Audio();
    final calendars = fakeSource(keychain: MemorySecureStore(), store: store);
    addTearDown(calendars.dispose);
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: shortcuts,
        calendars: calendars,
        days: days,
        tasks: library,
        meetingAudio: audio,
        hiddenNotesGate: hiddenNotesGate,
        kapyAi: kapyAi,
      ),
    );
    await until(tester, () => audio.watching);
    await settle(tester);
    return audio;
  }

  Future<void> quit(WidgetTester tester) async {
    await tester.pump(MeetingControlPanel.showTimeout);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.pump(MeetingControlPanel.showTimeout);
    await settle(tester);
  }

  MeetingRecorder recorder(WidgetTester tester) =>
      tester.widget<HomePage>(find.byType(HomePage)).meetingControl!.recorder;

  /// A call that starts, which Settings says to record by itself.
  Future<void> callStarts(WidgetTester tester, _Audio audio) async {
    audio.startCall(_zoom);
    await until(tester, () => recorder(tester).value is InProgress);
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, ShortcutAction action) async {
    final binding = shortcuts.bindingFor(action)!;
    final held = [
      if (binding.meta) LogicalKeyboardKey.metaLeft,
      if (binding.control) LogicalKeyboardKey.controlLeft,
      if (binding.alt) LogicalKeyboardKey.altLeft,
      if (binding.shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final key in held) {
      await tester.sendKeyDownEvent(key);
    }
    await tester.sendKeyDownEvent(binding.logicalKey);
    await tester.sendKeyUpEvent(binding.logicalKey);
    for (final key in held.reversed) {
      await tester.sendKeyUpEvent(key);
    }
    await settle(tester);
  }

  Future<void> tapTab(WidgetTester tester, String title) async {
    final row = tester.widget<NoteTabRow>(find.byType(NoteTabRow));
    final tab = row.tabs.firstWhere((tab) => tab.title == title);
    await tester.tap(find.byKey(ValueKey('note-tab-${tab.id}')));
    await settle(tester);
  }

  final top = find.byKey(const ValueKey('page-meeting-row'));
  Finder inTop(String text) =>
      find.descendant(of: top, matching: find.text(text));
  final line = find.byKey(const ValueKey('note-meeting-line'));
  Finder besideLine(String key) => find.byKey(ValueKey(key));

  /// A note made from a meeting on now, whose line offers Record.
  String meetingNote(String title, {String body = ''}) {
    final id = notes.create(body: '$title\n$body').id;
    final now = DateTime.now();
    days.setMeeting(
      id,
      NoteMeeting(
        source: MeetingSource.google,
        calendar: 'work',
        event: title.toLowerCase(),
        title: title,
        start: now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
        end: now.add(const Duration(minutes: 25)).millisecondsSinceEpoch,
      ),
    );
    return id;
  }

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('${platform.name}: a call Kapy noticed by itself shows its '
        'time, Stop and Stop and delete at the top of Notes, Tasks and '
        'Calendar, and nothing before or after', (tester) async {
      await notes.load();
      notes.create(body: 'Agenda\nThings to say');
      final audio = await launch(tester, platform: platform, tasks: true);
      expect(top, findsNothing, reason: 'nothing before the call');

      await callStarts(tester, audio);
      expect(top, findsOneWidget);
      expect(
        find.descendant(
          of: top,
          matching: find.textContaining(RegExp(r'^0:0\d$')),
        ),
        findsOneWidget,
      );
      expect(inTop('Stop'), findsOneWidget);
      expect(inTop('Stop and delete'), findsOneWidget);
      expect(find.bySemanticsLabel('Stop recording'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Stop and delete. Deletes what was recorded so far. Your own '
          'notes stay',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'^Recording, 0:0\d\. Off the record$')),
        findsOneWidget,
      );
      for (final chip in [
        'note-meeting-off-the-record',
        'note-meeting-stop',
        'note-meeting-stop-and-delete',
      ]) {
        expect(
          tester
              .getSize(
                find.descendant(of: top, matching: find.byKey(ValueKey(chip))),
              )
              .height,
          24,
          reason: "the note's own chips",
        );
      }

      await press(tester, ShortcutAction.showTasks);
      expect(find.textContaining('Add a task'), findsWidgets);
      expect(inTop('Stop'), findsOneWidget, reason: 'on Tasks');
      await press(tester, ShortcutAction.showCalendar);
      expect(inTop('Stop'), findsOneWidget, reason: 'on Calendar');
      await press(tester, ShortcutAction.showNotes);
      expect(inTop('Stop'), findsOneWidget);

      await tester.tap(inTop('Stop'));
      await until(tester, () => audio.calledLog.contains('stop'));
      // The recording is put away on disk before the row goes.
      await until(tester, () => top.evaluate().isEmpty);
      await settle(tester);
      expect(top, findsNothing, reason: 'nothing after it');
      expect(tester.takeException(), isNull);
      await quit(tester);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets("a Mac's own control stands over every window, so the page has "
      'no row; with a notification for the control instead, it has', (
    tester,
  ) async {
    final audio = await launch(tester, platform: TargetPlatform.macOS);
    await callStarts(tester, audio);
    expect(recorder(tester).value, isA<InProgress>());
    expect(top, findsNothing);

    tester
            .widget<HomePage>(find.byType(HomePage))
            .meetingControl!
            .prefs
            .controlIsNotification =
        true;
    await until(tester, () => top.evaluate().isNotEmpty);
    await settle(tester);
    expect(inTop('Stop'), findsOneWidget);
    await tester.tap(inTop('Stop and delete'));
    await until(tester, () => top.evaluate().isEmpty);
    await settle(tester);
    expect(top, findsNothing);
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('at 400 wide the row wraps whole, off the record too', (
    tester,
  ) async {
    await notes.load();
    notes.create(body: 'Agenda\nThings to say');
    // Asked first, then Record: a recording the person started is never
    // put away for want of the control's window, which never comes here.
    MeetingPrefs(store).start = MeetingStart.ask;
    final audio = await launch(
      tester,
      platform: TargetPlatform.windows,
      size: const Size(400, 700),
    );
    double noteTop() => tester.getRect(find.byType(NoteField).first).top;
    final before = noteTop();
    audio.startCall(_zoom);
    await until(tester, () => recorder(tester).value is Asked);
    unawaited(
      tester.widget<HomePage>(find.byType(HomePage)).meetingControl!.record(),
    );
    await until(tester, () => top.evaluate().isNotEmpty);
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: top,
        matching: find.byKey(const ValueKey('note-meeting-off-the-record')),
      ),
    );
    await until(tester, () => find.byTooltip('Resume').evaluate().isNotEmpty);
    await settle(tester);
    expect(
      find.descendant(
        of: top,
        matching: find.textContaining('Off the record · 0:0'),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Resume'), findsOneWidget);
    final window = Offset.zero & const Size(400, 700);
    for (final words in ['Stop', 'Stop and delete']) {
      final rect = tester.getRect(inTop(words));
      expect(window.contains(rect.topLeft), isTrue, reason: words);
      expect(window.contains(rect.bottomRight), isTrue, reason: words);
    }
    expect(
      noteTop(),
      greaterThanOrEqualTo(tester.getRect(top).bottom),
      reason: 'the note starts below it, not under it',
    );
    expect(
      noteTop() - before,
      closeTo(tester.getSize(top).height, 0.5),
      reason: 'moved down by the row alone',
    );
    final edge = find.descendant(
      of: find.byType(RowEdge),
      matching: find.byType(Container),
    );
    final fade =
        (tester.widget<Container>(edge).decoration! as BoxDecoration).gradient!
            as LinearGradient;
    final edgeRect = tester.getRect(edge);
    expect(
      edgeRect.top + edgeRect.height * fade.stops![1],
      greaterThanOrEqualTo(tester.getRect(top).bottom - 0.5),
      reason: 'a note scrolled under the row is hidden behind it',
    );
    expect(
      edgeRect.bottom,
      closeTo(tester.getRect(top).bottom + RowEdge.gap, 0.5),
      reason: 'and fades out where its words start',
    );
    expect(tester.takeException(), isNull);
    await tester.tap(inTop('Stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets("a meeting's note recorded from its Record shows the recording "
      'under its line and not at the top; another note in front has it at '
      'the top; and the recording goes into that note', (tester) async {
    await notes.load();
    final other = notes.create(body: 'Other note\n').id;
    final id = meetingNote('Design sync');
    final audio = await launch(tester, platform: TargetPlatform.windows);
    expect(line, findsOneWidget);
    await tester.tap(besideLine('note-meeting-record'));
    await until(
      tester,
      () => besideLine('note-meeting-stop').evaluate().isNotEmpty,
    );
    await settle(tester);
    expect(besideLine('note-meeting-stop'), findsOneWidget);
    expect(top, findsNothing, reason: 'its own note shows it');

    await tapTab(tester, 'Other note');
    expect(line, findsNothing);
    expect(inTop('Stop'), findsOneWidget, reason: 'another note in front');
    await tapTab(tester, 'Design sync');
    expect(line, findsOneWidget);
    expect(top, findsNothing);

    audio.play(const Duration(seconds: 2));
    await tester.tap(besideLine('note-meeting-stop'));
    await until(
      tester,
      () => notes.byId(id)!.attachments.whereType<NoteMeetingRef>().isNotEmpty,
    );
    expect(
      notes.notes.where(
        (note) => note.attachments.whereType<NoteMeetingRef>().isNotEmpty,
      ),
      hasLength(1),
      reason: 'no note of its own',
    );
    expect(notes.byId(other)!.attachments, isEmpty);
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets("at 400 wide a meeting's note recording goes under its line, "
      'which keeps its time whole', (tester) async {
    await notes.load();
    meetingNote('Design sync');
    final audio = await launch(
      tester,
      platform: TargetPlatform.windows,
      size: const Size(400, 700),
    );
    await tester.tap(besideLine('note-meeting-record'));
    await until(
      tester,
      () => besideLine('note-meeting-stop').evaluate().isNotEmpty,
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    final words = find.descendant(of: line, matching: find.byType(Text));
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: words, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: 'its time whole');
    final stop = tester.getRect(besideLine('note-meeting-stop'));
    expect(stop.top, greaterThanOrEqualTo(tester.getRect(line).bottom));
    expect(stop.right, lessThanOrEqualTo(400));
    await tester.tap(besideLine('note-meeting-stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets("another meeting's note shows nothing of a call it isn't; the "
      "top row has it, and the meeting's note looks as before after", (
    tester,
  ) async {
    await notes.load();
    meetingNote('Design sync');
    final audio = await launch(tester, platform: TargetPlatform.windows);
    expect(besideLine('note-meeting-record'), findsOneWidget);

    await callStarts(tester, audio);
    expect(line, findsOneWidget);
    expect(besideLine('note-meeting-record'), findsNothing);
    expect(
      find.descendant(
        of: find.ancestor(of: line, matching: find.byType(Wrap)).first,
        matching: find.text('Stop'),
      ),
      findsNothing,
      reason: 'not its recording',
    );
    expect(inTop('Stop'), findsOneWidget);

    await tester.tap(inTop('Stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    // The recording is put away on disk before the row goes.
    await until(tester, () => top.evaluate().isEmpty);
    await settle(tester);
    expect(top, findsNothing);
    expect(besideLine('note-meeting-record'), findsOneWidget);
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a hidden meeting note shows its recording only while Hidden '
      'Notes are open; once they lock, the top of the page has it', (
    tester,
  ) async {
    await notes.load();
    notes.create(body: 'Plain note\n');
    final id = meetingNote('Private sync');
    notes.hide(id);
    final audio = await launch(
      tester,
      platform: TargetPlatform.windows,
      hiddenNotesGate: _OpenGate(),
    );
    await press(tester, ShortcutAction.toggleHiddenFolder);
    await tester.tap(find.text('Private sync').last);
    await settle(tester);
    await tester.tap(besideLine('note-meeting-record'));
    await until(
      tester,
      () => besideLine('note-meeting-stop').evaluate().isNotEmpty,
    );
    await settle(tester);
    expect(besideLine('note-meeting-stop'), findsOneWidget);
    expect(top, findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await settle(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.text('Private sync'), findsNothing);
    expect(line, findsNothing);
    expect(besideLine('note-meeting-stop'), findsOneWidget);
    expect(inTop('Stop'), findsOneWidget, reason: 'the one Stop is at the top');
    await tester.tap(inTop('Stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets("a meeting's note scrolled past its line has the recording at "
      'the top, and back up, under its line again', (tester) async {
    await notes.load();
    meetingNote(
      'Design sync',
      body: [for (var i = 0; i < 120; i++) 'Point $i'].join('\n'),
    );
    final audio = await launch(tester, platform: TargetPlatform.linux);
    final page = tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(NoteEditor),
            matching: find.byType(Scrollable),
          ),
        )
        .reduce(
          (a, b) =>
              a.position.maxScrollExtent >= b.position.maxScrollExtent ? a : b,
        );
    page.position.jumpTo(0);
    await settle(tester);
    await tester.tap(besideLine('note-meeting-record'));
    await until(
      tester,
      () => besideLine('note-meeting-stop').evaluate().isNotEmpty,
    );
    await settle(tester);
    expect(top, findsNothing, reason: 'its own note shows it');

    page.position.jumpTo(page.position.maxScrollExtent);
    await settle(tester);
    expect(top, findsOneWidget, reason: 'its line is out of sight');
    expect(inTop('Stop').hitTestable(), findsOneWidget);

    page.position.jumpTo(0);
    await settle(tester);
    expect(top, findsNothing);
    expect(besideLine('note-meeting-stop').hitTestable(), findsOneWidget);
    audio.play(const Duration(seconds: 2));
    await tester.tap(besideLine('note-meeting-stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("a meeting's note closed while scrolled past its line, and "
      'opened again there, has the recording at the top', (tester) async {
    await notes.load();
    meetingNote(
      'Design sync',
      body: [for (var i = 0; i < 120; i++) 'Point $i'].join('\n'),
    );
    notes.create(body: 'Other note\n');
    final audio = await launch(tester, platform: TargetPlatform.linux);
    ScrollPosition page() => tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(NoteEditor),
            matching: find.byType(Scrollable),
          ),
        )
        .map((scrollable) => scrollable.position)
        .reduce((a, b) => a.maxScrollExtent >= b.maxScrollExtent ? a : b);
    await tapTab(tester, 'Design sync');
    page().jumpTo(0);
    await settle(tester);
    await tester.tap(besideLine('note-meeting-record'));
    await until(
      tester,
      () => besideLine('note-meeting-stop').evaluate().isNotEmpty,
    );
    page().jumpTo(page().maxScrollExtent);
    await settle(tester);
    expect(top, findsOneWidget);

    await press(tester, ShortcutAction.closeTab);
    expect(line, findsNothing);
    expect(top, findsOneWidget, reason: 'another note in front');
    await press(tester, ShortcutAction.reopenTab);
    expect(page().pixels, greaterThan(500), reason: 'opens at its caret');
    expect(inTop('Stop').hitTestable(), findsOneWidget);

    audio.play(const Duration(seconds: 2));
    await tester.tap(inTop('Stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("a meeting's note closed while scrolled past its line, and "
      'opened again at its top, shows the recording once', (tester) async {
    await notes.load();
    meetingNote(
      'Design sync',
      body: [for (var i = 0; i < 120; i++) 'Point $i'].join('\n'),
    );
    notes.create(body: 'Other note\n');
    final audio = await launch(tester, platform: TargetPlatform.linux);
    ScrollPosition page() => tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(NoteEditor),
            matching: find.byType(Scrollable),
          ),
        )
        .map((scrollable) => scrollable.position)
        .reduce((a, b) => a.maxScrollExtent >= b.maxScrollExtent ? a : b);
    await tapTab(tester, 'Design sync');
    page().jumpTo(0);
    await settle(tester);
    await tester.tapAt(
      tester.getTopLeft(find.byType(NoteField).first) + const Offset(24, 12),
    );
    await settle(tester);
    await tester.tap(besideLine('note-meeting-record'));
    await until(
      tester,
      () => besideLine('note-meeting-stop').evaluate().isNotEmpty,
    );
    page().jumpTo(page().maxScrollExtent);
    await settle(tester);
    expect(top, findsOneWidget);

    await press(tester, ShortcutAction.closeTab);
    expect(line, findsNothing);
    await press(tester, ShortcutAction.reopenTab);
    expect(page().pixels, lessThan(1), reason: 'opens at its caret, the top');
    expect(top, findsNothing);
    expect(besideLine('note-meeting-stop').hitTestable(), findsOneWidget);

    audio.play(const Duration(seconds: 2));
    await tester.tap(besideLine('note-meeting-stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Settings, and Kapy AI made large where its sheet is drawn, '
      'cover the page for the live control; a menu does not', (tester) async {
    final wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    addTearDown(() => kapyAiAvailable = wasAvailable);
    await notes.load();
    notes.create(body: 'Agenda\nThings to say');
    final audio = await launch(
      tester,
      platform: TargetPlatform.linux,
      kapyAi: FakeKapyAi(),
    );
    final control = tester
        .widget<HomePage>(find.byType(HomePage))
        .meetingControl!;
    await callStarts(tester, audio);
    expect(control.pageCovered.value, isFalse);

    await press(tester, ShortcutAction.openSettings);
    expect(control.pageCovered.value, isTrue, reason: 'Settings');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(control.pageCovered.value, isFalse);

    await press(tester, ShortcutAction.kapyAiLargeView);
    expect(find.byKey(const ValueKey('kapy-ai-large')), findsOneWidget);
    expect(control.pageCovered.value, isTrue, reason: 'Kapy AI large');
    tester.view.physicalSize = const Size(600, 760);
    await settle(tester);
    expect(find.byKey(const ValueKey('kapy-ai-large')), findsNothing);
    expect(control.pageCovered.value, isFalse, reason: 'only the panel fits');
    tester.view.physicalSize = const Size(1100, 760);
    await settle(tester);
    expect(control.pageCovered.value, isTrue);
    await press(tester, ShortcutAction.kapyAiLargeView);
    expect(control.pageCovered.value, isFalse, reason: 'back to the panel');
    await press(tester, ShortcutAction.toggleKapyAi);

    await tester.tapAt(
      tester.getCenter(find.byType(NoteField).first),
      buttons: kSecondaryButton,
    );
    await settle(tester);
    expect(find.text('Select all'), findsOneWidget);
    expect(control.pageCovered.value, isFalse, reason: 'a menu');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);

    await tester.tap(inTop('Stop'));
    await until(tester, () => audio.calledLog.contains('stop'));
    await quit(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
