import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show
        AppLifecycleState,
        FocusManager,
        Scrollable,
        ScrollableState,
        SizedBox,
        ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/billing/note_limit.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/core/mac_menu_bar.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_notes.dart';
import 'package:kapy_notes/meetings/meeting_outline.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart'
    show Asked, InProgress, OffTheRecord;
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/home_page.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../calendar/calendar_fakes.dart';
import '../sync/fake_server.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'zoom.us');
const _panel = MethodChannel('kapynotes/meeting_control');

/// The Mac's meeting audio, as [FakeMeetingAudio] plays it.
class _MacAudio extends FakeMeetingAudio implements PlatformMeetingAudio {
  @override
  Future<bool> microphoneRefused() async => false;

  @override
  Future<Uint8List?> appIcon(String bundleId) async => null;
}

/// Terms with a limit of five notes once a trial is over.
class _TermsApi implements PlanTermsApi {
  @override
  Future<PlanTermsAnswer> fetch() async =>
      const PlanTermsAnswer(enforced: true, trialDays: 14, freeNoteLimit: 5);
}

/// Where the app keeps the meetings folder.
class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;
}

/// The real app and its home page, with [FakeMeetingAudio] for the Mac's.
void main() {
  late Directory root;
  late MemoryLocalStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('meeting-app');
    PathProviderPlatform.instance = _Paths(root);
    store = MemoryLocalStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _panel,
          (call) async => switch (call.method) {
            'isSupported' => true,
            // A view that never comes: the control gives up on it only
            // after [MeetingControlPanel.showTimeout], past a call's end.
            'show' => 99,
            _ => null,
          },
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_panel, null);
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<_MacAudio> launch(
    WidgetTester tester, {
    Account? account,
    DesktopIntegration? desktopIntegration,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 760);
    addTearDown(tester.view.reset);
    await notes.load();
    prefs.load();
    final audio = _MacAudio();
    final calendars = fakeSource(keychain: MemorySecureStore(), store: store);
    addTearDown(calendars.dispose);
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store),
        account: account,
        calendars: calendars,
        meetingAudio: audio,
        desktopIntegration: desktopIntegration,
      ),
    );
    return audio;
  }

  /// Real time passes, for the files the recorder writes, and the app's
  /// own in steps: with a frame drawn after each while the window [draws],
  /// and none at all while it doesn't.
  Future<void> until(
    WidgetTester tester,
    bool Function() done, {
    bool draws = true,
  }) async {
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('timed out');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      const step = Duration(milliseconds: 200);
      if (draws) {
        await tester.pump(step);
      } else {
        await tester.binding.delayed(step);
      }
    }
  }

  /// A call Settings says to record by itself, two seconds long.
  Future<void> call(
    WidgetTester tester,
    _MacAudio audio, {
    bool draws = true,
  }) async {
    await until(tester, () => audio.watching, draws: draws);
    audio.startCall(_zoom);
    await until(tester, () => audio.capturing, draws: draws);
    audio.play(const Duration(seconds: 2));
    audio.endCall(_zoom);
    await until(tester, () => audio.calledLog.contains('stop'), draws: draws);
  }

  /// The notes a meeting's recording is in.
  List<String> meetingNotes() => [
    for (final note in notes.notes)
      if (note.attachments.whereType<NoteMeetingRef>().isNotEmpty) note.id,
  ];

  Future<void> quit(WidgetTester tester) async {
    await tester.pump(MeetingControlPanel.showTimeout);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(MeetingControlPanel.showTimeout);
    // A read of a meeting's folder still under way holds its file open, and
    // Windows deletes no open file: let each step of it finish.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  HomePage home(WidgetTester tester) =>
      tester.widget<HomePage>(find.byType(HomePage));

  testWidgets('the home page is handed the live control once there is one, '
      'the same page as before', (tester) async {
    final audio = await launch(tester);
    await tester.pump();
    final page = tester.state(find.byType(HomePage));
    await until(tester, () => audio.watching);
    expect(home(tester).meetingControl, isNotNull);
    expect(tester.state(find.byType(HomePage)), same(page));
    await quit(tester);
  });

  // KAP-1092: on every computer, a meeting is recorded by hand from ⌘K or
  // Ctrl+K, without a call or a calendar, and stopped from there.
  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  ]) {
    testWidgets('on ${platform.name}, Ctrl+K records a meeting with no call, '
        'then takes it off the record, back on, and stops it', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final audio = await launch(tester);
      await until(tester, () => audio.watching);
      final control = home(tester).meetingControl!;
      final modifier = platform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;

      Future<void> command(String title) async {
        await tester.pump(const Duration(seconds: 1));
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump(const Duration(milliseconds: 400));
        final row = find.byKey(ValueKey('command-menu-row-$title'));
        expect(row, findsOneWidget, reason: title);
        await tester.tap(row);
        await tester.pump(const Duration(milliseconds: 400));
      }

      await command('Record meeting');
      await until(tester, () => control.recorder.value is InProgress);
      expect((control.recorder.value as InProgress).call, isNull);
      await command('Off the record');
      await until(tester, () => control.recorder.value is OffTheRecord);
      await command('Resume recording');
      await until(tester, () => control.recorder.value is! OffTheRecord);
      expect(control.recorder.value, isA<InProgress>());
      await command('Stop recording');
      await until(tester, () => control.recorder.value is! InProgress);
      await quit(tester);
    });
  }

  testWidgets("the Mac's Note menu holds the recording's commands, greyed "
      'until one is under way, and Stop and Delete… asks first', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final updates = <Map<Object?, Object?>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(MacMenuBar.channel, (call) async {
      if (call.method == 'update') updates.add(call.arguments as Map);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(MacMenuBar.channel, null),
    );
    Map<String, Map<Object?, Object?>> recording() => {
      for (final item in (updates.last['note']! as List).last as List)
        (item as Map)['id'] as String: item,
    };
    List<String> enabled() => [
      for (final MapEntry(:key, :value) in recording().entries)
        if (value['enabled'] == true) key,
    ];
    Future<void> choose(String id) async {
      await messenger.handlePlatformMessage(
        MacMenuBar.channel.name,
        MacMenuBar.channel.codec.encodeMethodCall(MethodCall('choose', id)),
        (_) {},
      );
      await tester.pump();
    }

    final audio = await launch(tester);
    await until(tester, () => audio.watching);
    final control = home(tester).meetingControl!;
    final typed = notes.create(body: 'Agenda\nWhat I typed in the call\n');
    expect(recording().keys, [
      'recordMeeting',
      'offTheRecord',
      'stopRecording',
      'splitRecording',
      'copyChatLine',
      'stopAndDeleteRecording',
    ]);
    expect(recording()['stopAndDeleteRecording']!['title'], 'Stop and Delete…');
    expect(enabled(), ['recordMeeting']);
    expect(recording().values.where((item) => item['keys'] != null), isEmpty);

    await choose('recordMeeting');
    await until(tester, () => control.recorder.value is InProgress);
    await until(tester, () => !enabled().contains('recordMeeting'));
    expect(enabled(), [
      'offTheRecord',
      'stopRecording',
      'splitRecording',
      'copyChatLine',
      'stopAndDeleteRecording',
    ]);
    expect(recording()['offTheRecord']!['checked'], isFalse);

    await choose('offTheRecord');
    await until(tester, () => control.recorder.value is OffTheRecord);
    await until(tester, () => recording()['offTheRecord']!['checked'] == true);
    await choose('offTheRecord');
    await until(tester, () => control.recorder.value is! OffTheRecord);

    await choose('stopAndDeleteRecording');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Stop and delete this recording?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(control.recorder.value, isA<InProgress>(), reason: 'kept');

    final own = [for (final note in notes.notes) note.id];
    expect(own, contains(typed.id));
    await choose('stopAndDeleteRecording');
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        'Recording stops, and what was recorded so far is deleted. No notes '
        'are written from it, and your own notes stay.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('confirm-delete')));
    await until(tester, () => control.recorder.value is! InProgress);
    await until(tester, () => enabled().length == 1);
    await tester.pump(const Duration(seconds: 1));
    expect(meetingNotes(), isEmpty, reason: 'no notes are written from it');
    expect(
      [for (final note in notes.notes) note.id],
      own,
      reason: 'your own notes stay',
    );
    expect(notes.byId(typed.id)!.body, typed.body);
    expect(
      Directory('${root.path}/meetings').existsSync()
          ? Directory('${root.path}/meetings').listSync()
          : const <FileSystemEntity>[],
      isEmpty,
      reason: 'nothing of it stays behind',
    );

    await choose('recordMeeting');
    await until(tester, () => control.recorder.value is InProgress);
    final first = (control.recorder.value as InProgress).startedAt;
    await choose('stopAndDeleteRecording');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Stop and delete this recording?'), findsOneWidget);
    await choose('splitRecording');
    await until(
      tester,
      () => switch (control.recorder.value) {
        InProgress(:final startedAt) => startedAt != first,
        _ => false,
      },
    );
    final second = (control.recorder.value as InProgress).startedAt;
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('Stop and delete this recording?'),
      findsNothing,
      reason: 'the recording it asked about has ended, so it closes',
    );
    expect(
      (control.recorder.value as InProgress).startedAt,
      second,
      reason: 'the one started since stays',
    );
    await choose('stopRecording');
    await until(tester, () => control.recorder.value is! InProgress);
    await quit(tester);
  });

  group('a recording that ends gets its note at once', () {
    setUp(() => MeetingPrefs(store).start = MeetingStart.record);

    testWidgets('while the window draws', (tester) async {
      final audio = await launch(tester);
      await call(tester, audio);
      await until(tester, () => meetingNotes().isNotEmpty);
      expect(meetingNotes(), hasLength(1));
      await quit(tester);
    });

    testWidgets('with no frame drawn since the app opened', (tester) async {
      final audio = await launch(tester);
      await call(tester, audio, draws: false);
      await until(tester, () => meetingNotes().isNotEmpty, draws: false);
      expect(meetingNotes(), hasLength(1));
      await quit(tester);
    });

    testWidgets('under the first-run steps', (tester) async {
      store.data[Onboarding.setupKey] = false;
      final audio = await launch(tester);
      await call(tester, audio);
      await until(tester, () => meetingNotes().isNotEmpty);
      expect(meetingNotes(), hasLength(1));
      await quit(tester);
    });

    testWidgets(
      'with no speech model the control skips Writing and says what the note holds',
      (tester) async {
        final audio = await launch(tester);
        await until(tester, () => audio.watching);
        final control = home(tester).meetingControl!;
        final faces = <ControlFace>[];
        void seen() => faces.add(control.face);
        control.addListener(seen);
        await call(tester, audio);
        await until(tester, () => control.face is ControlReady);
        control.removeListener(seen);
        expect(faces.whereType<ControlWriting>(), isEmpty);
        final ready = (control.face as ControlReady).notes;
        expect(ready.noteId, meetingNotes().single);
        expect(ready.title, startsWith('Meeting at '));
        expect(
          ready.holds,
          NotesHold.recording,
          reason: 'no speech model on this computer',
        );
        control.closeReady();
        await quit(tester);
      },
    );

    testWidgets('the home page says which note is in front', (tester) async {
      await notes.load();
      final open = notes.create(body: 'Agenda\n').id;
      final audio = await launch(tester);
      await until(tester, () => audio.watching);
      final writer = home(tester).meetingNotes!;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(writer.inFront!(open), isTrue);
      expect(writer.inFront!('not-a-note'), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(writer.inFront!(open), isFalse, reason: 'another app in front');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await quit(tester);
    });

    testWidgets('the control says nothing about a note in front or in Hidden '
        'Notes, and says what the rest hold', (tester) async {
      await notes.load();
      final kept = notes.create(body: 'Standup\n').id;
      final hidden = notes.create(body: 'Private\n').id;
      notes.hide(hidden);
      final open = notes.create(body: 'Agenda\n').id;
      final audio = await launch(tester);
      await until(tester, () => audio.watching);
      final writer = home(tester).meetingNotes!;
      final control = home(tester).meetingControl!;
      final about = MeetingAbout(
        title: 'Standup',
        startedAt: DateTime(2027, 1, 8, 10),
        people: const [],
      );
      final ref = NoteMeetingRef(
        offset: 0,
        hash: '${NoteMeetingRef.hashPrefix}20270108T100000-a9ee088e',
        key: Uint8List(32),
        startedAt: 0,
        durationMs: const Duration(minutes: 12).inMilliseconds,
        stage: MeetingNoteStage.done,
        outline: MeetingOutline(
          engine: 'cloud',
          at: 0,
          summary: 'The launch moves.',
          todos: const [MeetingTodo('Confirm'), MeetingTodo('Send')],
        ),
      );
      void tell(MeetingNoteNews news) {
        writer.onNews!(news);
      }

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(writer.inFront!(open), isTrue);
      tell(MeetingNoteWriting(open, about, left: null, notes: true));
      expect(control.face, isA<ControlHidden>(), reason: 'the note in front');
      tell(MeetingNoteWriting(hidden, about, left: null, notes: true));
      expect(control.face, isA<ControlHidden>(), reason: 'in Hidden Notes');

      tell(MeetingNoteWriting(kept, about, left: null, notes: false));
      expect((control.face as ControlWriting).notes, isFalse);
      tell(MeetingNoteSettled(kept, about, ref));
      final ready = (control.face as ControlReady).notes;
      expect(ready.noteId, kept);
      expect(ready.holds, NotesHold.notes);
      expect(ready.todos, 2);
      control.closeReady();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tell(MeetingNoteWriting(open, about, left: null, notes: true));
      expect(
        control.face,
        isA<ControlWriting>(),
        reason: 'another app in front',
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tell(MeetingNoteSettled(open, about, ref));
      expect(
        control.face,
        isA<ControlHidden>(),
        reason: 'Writing ends, and nothing is said of the note in front',
      );
      await quit(tester);
    });

    testWidgets('the summon shortcut opens the note Notes are ready names, '
        'and puts it away', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final name in [
        'window_manager',
        'tray_manager',
        'kapynotes/menubar_panel',
      ]) {
        final channel = MethodChannel(name);
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method.startsWith('is') ? false : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      final integration = DesktopIntegration(layoutPrefs: prefs);
      final audio = await launch(tester, desktopIntegration: integration);
      await until(tester, () => audio.watching);
      final control = home(tester).meetingControl!;
      final writer = home(tester).meetingNotes!;
      expect(integration.summonInstead!(), isFalse, reason: 'nothing to open');
      await call(tester, audio);
      await until(tester, () => control.face is ControlReady);
      final noteId = (control.face as ControlReady).notes.noteId;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(writer.inFront!(noteId), isFalse);
      expect(integration.summonInstead!(), isTrue);
      expect(control.face, isA<ControlHidden>());
      await until(tester, () => writer.inFront!(noteId));
      await quit(tester);
    });

    testWidgets('Open shows the meeting note from its title with no caret in '
        'it, and other ways in still open a note to type in', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final name in [
        'window_manager',
        'tray_manager',
        'kapynotes/menubar_panel',
      ]) {
        final channel = MethodChannel(name);
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method.startsWith('is') ? false : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      await notes.load();
      final agenda = notes.create(body: 'Agenda\n').id;
      final integration = DesktopIntegration(layoutPrefs: prefs);
      final audio = await launch(tester, desktopIntegration: integration);
      await until(tester, () => audio.watching);
      final control = home(tester).meetingControl!;
      final writer = home(tester).meetingNotes!;
      await call(tester, audio);
      await until(tester, () => control.face is ControlReady);
      final noteId = (control.face as ControlReady).notes.noteId;
      final note = notes.byId(noteId)!;
      notes.updateDocument(
        noteId,
        [
          note.body.trimRight(),
          for (var i = 1; i <= 80; i++) 'Line $i of what was typed',
          '',
        ].join('\n'),
        note.formats,
        note.attachments,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      bool typingIn(String id) =>
          FocusManager.instance.primaryFocus?.debugLabel == 'note-editor:$id';
      double scrolled() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(NoteEditor),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .pixels;

      integration.window!.openNote(agenda);
      await until(tester, () => writer.inFront!(agenda) && typingIn(agenda));

      expect(integration.summonInstead!(), isTrue);
      await until(tester, () => writer.inFront!(noteId));
      await tester.pump();
      expect(typingIn(noteId), isFalse, reason: 'no caret in the meeting note');
      expect(scrolled(), 0, reason: 'its title at the top');

      integration.window!.openNote(agenda);
      await until(tester, () => writer.inFront!(agenda));
      integration.window!.openNote(noteId);
      await until(tester, () => writer.inFront!(noteId) && typingIn(noteId));
      await tester.pump();
      expect(scrolled(), greaterThan(0), reason: 'the caret at the end');
      await quit(tester);
    });

    testWidgets('once, when the app quits as it ends', (tester) async {
      final audio = await launch(tester);
      await call(tester, audio);
      // The quit the system asks for, which waits for the recording to be
      // held, however busy the machine, rather than a fixed while.
      var quitted = false;
      unawaited(
        tester.binding.handleRequestAppExit().then((_) => quitted = true),
      );
      await until(tester, () => quitted);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(MeetingControlPanel.showTimeout);
      final again = await launch(tester);
      await until(tester, () => again.watching);
      await until(tester, () => meetingNotes().isNotEmpty);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(meetingNotes(), hasLength(1));
      await quit(tester);
    });

    testWidgets('Open shows the meeting note from its title even where it was '
        'open and typed in, and coming back leaves it be until it is typed in '
        'or left', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final name in [
        'window_manager',
        'tray_manager',
        'kapynotes/menubar_panel',
      ]) {
        final channel = MethodChannel(name);
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method.startsWith('is') ? false : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      await notes.load();
      final agenda = notes.create(body: 'Agenda\n').id;
      final integration = DesktopIntegration(layoutPrefs: prefs);
      final audio = await launch(tester, desktopIntegration: integration);
      await until(tester, () => audio.watching);
      final control = home(tester).meetingControl!;
      final writer = home(tester).meetingNotes!;
      await call(tester, audio);
      await until(tester, () => control.face is ControlReady);
      final noteId = (control.face as ControlReady).notes.noteId;
      final note = notes.byId(noteId)!;
      notes.updateDocument(
        noteId,
        [
          note.body.trimRight(),
          for (var i = 1; i <= 80; i++) 'Line $i of what was typed',
          '',
        ].join('\n'),
        note.formats,
        note.attachments,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      bool typingIn(String id) =>
          FocusManager.instance.primaryFocus?.debugLabel == 'note-editor:$id';
      double scrolled() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(NoteEditor),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .pixels;
      Future<void> frames() async {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      // Open and typed in, to its end: Open still shows its title.
      integration.window!.openNote(noteId);
      await until(tester, () => writer.inFront!(noteId) && typingIn(noteId));
      await frames();
      expect(scrolled(), greaterThan(0));
      expect(integration.summonInstead!(), isTrue);
      await frames();
      expect(typingIn(noteId), isFalse, reason: 'already open, no caret');
      expect(scrolled(), 0, reason: 'already open, its title at the top');

      // Scrolled down and left for another note: Open shows its title.
      tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(NoteEditor),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .jumpTo(400);
      await frames();
      expect(scrolled(), 400);
      integration.window!.openNote(agenda);
      await until(tester, () => writer.inFront!(agenda));
      control.ready(
        NotesReady(
          noteId: noteId,
          title: 'Call',
          length: const Duration(seconds: 2),
          todos: 0,
          holds: NotesHold.recording,
        ),
      );
      expect(integration.summonInstead!(), isTrue);
      await until(tester, () => writer.inFront!(noteId));
      await frames();
      expect(scrolled(), 0, reason: 'not where it was left');

      // Coming back to the window, put away, leaves it be.
      integration
        ..onWindowMinimize()
        ..onWindowFocus();
      await frames();
      expect(typingIn(noteId), isFalse, reason: 'still being read');

      // Typed in once, coming back is coming back to the middle of it.
      final editor = tester.state<NoteEditorState>(find.byType(NoteEditor));
      editor.focusHere();
      await frames();
      expect(typingIn(noteId), isTrue);
      FocusManager.instance.primaryFocus?.unfocus();
      await frames();
      integration
        ..onWindowMinimize()
        ..onWindowFocus();
      await frames();
      expect(typingIn(noteId), isTrue, reason: 'it was typed in');
      await quit(tester);
    });
  });

  group('at the free note limit', () {
    late Account account;

    /// A signed-out Mac whose own trial ended a week ago, with [count] of
    /// its five notes.
    Future<_MacAudio> launchWith(WidgetTester tester, int count) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final now = DateTime.now();
      store.data['plans.v1'] = {
        'enforced': true,
        'enforcedSince': now
            .subtract(const Duration(days: 21))
            .millisecondsSinceEpoch,
        'checkedAt': now.millisecondsSinceEpoch,
        'trialDays': 14,
        'freeNoteLimit': 5,
      };
      MeetingPrefs(store).start = MeetingStart.record;
      await notes.load();
      for (var i = 0; i < count; i++) {
        notes.create(body: 'Note $i');
      }
      final syncState = SyncState(store);
      account = Account(
        auth: FakeAuth(),
        syncApi: (_) => FakeApi(FakeServer()),
        keys: KeyStore(InMemorySecureStore()),
        notes: notes,
        state: syncState,
        store: store,
        tags: TagStore(store),
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          state: syncState,
          storage: MemoryDocStorage(),
        ),
      );
      final terms = PlanTerms(store: store, api: _TermsApi());
      account
        ..planTerms = terms
        ..noteLimit = NoteLimit(notes: notes, account: account, terms: terms);
      addTearDown(account.dispose);
      return launch(tester, account: account);
    }

    testWidgets('a call isn’t recorded by itself, but asked about', (
      tester,
    ) async {
      final audio = await launchWith(tester, 5);
      await until(tester, () => !account.noteLimit!.canCreate);
      await until(tester, () => audio.watching);
      audio.startCall(_zoom);
      // Asked about first, so what follows is not just too soon to see.
      await until(
        tester,
        () => home(tester).meetingControl!.recorder.value is Asked,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(audio.calledLog, isNot(contains('start')));
      await quit(tester);
    });

    testWidgets('a recording kept with no room waits, and gets its note '
        'once there is room', (tester) async {
      final audio = await launchWith(tester, 4);
      await until(tester, () => account.noteLimit!.limit != null);
      expect(account.noteLimit!.canCreate, isTrue);
      await until(tester, () => audio.watching);
      audio.startCall(_zoom);
      await until(tester, () => audio.capturing);
      final fifth = notes.create(body: 'Written during the call');
      expect(account.noteLimit!.canCreate, isFalse);
      audio.play(const Duration(seconds: 2));
      audio.endCall(_zoom);
      await until(tester, () => audio.calledLog.contains('stop'));
      // Kept and waiting, so the note is not just too soon to see.
      await until(tester, () => home(tester).meetingNotes!.waiting.isNotEmpty);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(meetingNotes(), isEmpty);

      notes.delete(fifth.id);
      await until(tester, () => meetingNotes().isNotEmpty);
      expect(meetingNotes(), hasLength(1));
      await quit(tester);
    });
  });

  // KAP-1009: the sound goes on its day, as Settings › Meetings says, even
  // while the app stays open and even for a recording still waiting to be
  // written down; its note then says so.
  testWidgets('a shorter Keep the sound takes a waiting recording past its '
      'new day at once, and its note says the sound was deleted', (
    tester,
  ) async {
    final started = DateTime.now().subtract(const Duration(days: 10));
    const name = '20270101T101500-a9ee088e';
    final dir = Directory('${root.path}/meetings/$name')
      ..createSync(recursive: true);
    File('${dir.path}/meeting.json').writeAsStringSync(
      jsonEncode({
        'startedAt': started.toIso8601String(),
        'pieces': {'1': 0},
        'finished': true,
        'tracks': ['call.m4a'],
        'pieceList': {
          'call': [
            [0, 60000000],
          ],
          'room': [],
        },
      }),
    );
    final sound = File('${dir.path}/call.m4a')..writeAsBytesSync([0]);
    await notes.load();
    const title = 'Weekly sync';
    final note = notes.create(
      body: '$title\n${NoteAttachmentRef.placeholder}\n',
      authored: false,
    );
    notes.updateDocument(note.id, note.body, const [], [
      NoteMeetingRef(
        offset: title.length + 1,
        hash: '${NoteMeetingRef.hashPrefix}$name',
        key: Uint8List(32),
        startedAt: started.millisecondsSinceEpoch,
        durationMs: 60000,
        stage: MeetingNoteStage.needsSpeech,
      ),
    ]);
    NoteMeetingRef ref() =>
        notes.byId(note.id)!.attachments.whereType<NoteMeetingRef>().single;

    // Asking the speech model whether it is ready reads the disk, which
    // takes real time.
    Future<void> slowly(bool Function() done) async {
      final end = DateTime.now().add(const Duration(seconds: 30));
      while (!done()) {
        if (DateTime.now().isAfter(end)) fail('timed out');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await launch(tester);
    await slowly(
      () =>
          ref().soundUntil ==
          started.add(const Duration(days: 30)).millisecondsSinceEpoch,
    );
    expect(ref().stage, MeetingNoteStage.needsSpeech);
    expect(sound.existsSync(), isTrue, reason: 'within the 30 days');

    home(tester).meetingPrefs!.keepSound = const Duration(days: 7);
    await slowly(() => ref().stage == MeetingNoteStage.soundGone);
    expect(sound.existsSync(), isFalse);
    expect(
      ref().soundUntil,
      started.add(const Duration(days: 7)).millisecondsSinceEpoch,
    );
    await quit(tester);
  });

  // KAPY-116: 1.40.0 crashed in the moment after a call ended, its
  // recording finished on disk and no note written. The next start gives
  // it its note, on every desktop, and the sweep leaves it be.
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('a recording a crash left with no note gets it at the next '
        'start, and is still there', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final started = DateTime.now().subtract(const Duration(hours: 2));
      const name = '20270101T101500-b9ee088e';
      final dir = Directory('${root.path}/meetings/$name')
        ..createSync(recursive: true);
      File('${dir.path}/meeting.json').writeAsStringSync(
        jsonEncode({
          'startedAt': started.toUtc().toIso8601String(),
          'pieces': {'1': 0},
          'finished': true,
          'placed': false,
          'tracks': ['call.m4a', 'room.m4a'],
          'pieceList': {
            'call': [
              [0, 60000000],
            ],
            'room': [
              [0, 60000000],
            ],
          },
        }),
      );
      final call = File('${dir.path}/call.m4a')..writeAsBytesSync([0]);
      final room = File('${dir.path}/room.m4a')..writeAsBytesSync([0]);
      // Hours old: the sweep at the start, which has run by now, would
      // have taken it.
      for (final file in [call, room, File('${dir.path}/meeting.json')]) {
        file.setLastModifiedSync(started);
      }

      await launch(tester);
      final end = DateTime.now().add(const Duration(seconds: 30));
      while (meetingNotes().isEmpty ||
          jsonDecode(
                File('${dir.path}/meeting.json').readAsStringSync(),
              )['placed'] !=
              true) {
        if (DateTime.now().isAfter(end)) fail('timed out');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(meetingNotes(), hasLength(1));
      final ref = notes
          .byId(meetingNotes().single)!
          .attachments
          .whereType<NoteMeetingRef>()
          .single;
      expect(ref.folder, name);
      expect(call.existsSync(), isTrue);
      expect(room.existsSync(), isTrue);
      await quit(tester);
    }, variant: TargetPlatformVariant.only(platform));
  }
}
