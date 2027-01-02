import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:kapy_notes/audio/voice_recorder.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/images/image_picker.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';

import 'package:kapy_notes/ui/account/encryption_pane.dart';
import 'package:kapy_notes/ui/account/password_row.dart';
import 'package:kapy_notes/ui/home_page.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:kapy_notes/ui/touch_sheet.dart';

import 'app_test.dart' show MemoryStore, showNotesList;
import 'sync/fake_server.dart' show FakeAuth;
import 'sync/sync_pane_test.dart' as sync show signedIn;
import 'quick_capture_test.dart' show stubLaunchIntent;
import 'support/note_driver.dart';
import 'test_fonts.dart';
import 'audio/voice_recording_controller_test.dart' show FakeVoiceRecorder;

late MemoryStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late RatesRepository rates;
late ShortcutPrefs shortcuts;
late List<String> imageRequests;

/// Launches the app the way a widget tap does: the platform is holding an
/// answer, and storage has not been read yet, so the app asks on the way up.
///
/// Deliberately not preloaded. A store that is already loaded takes the path
/// an app resuming from memory takes, which never asks anything.
Future<void> pumpLaunch(
  WidgetTester tester, {
  String? action,
  VoiceRecordingController? recording,
  LostImageRetriever? lostImageRetriever,
  bool settle = true,
  Duration answerAfter = Duration.zero,
  TaskLibrary? tasks,
}) async {
  stubLaunchIntent(action, after: answerAfter);
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: rates,
      prefs: prefs,
      shortcuts: shortcuts,
      recording: recording,
      tasks: tasks,
      phoneCameraAcquirer: (_) async {
        imageRequests.add('camera');
        return const [];
      },
      lostImageRetriever: lostImageRetriever,
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    store = MemoryStore();
    // Somebody who has used the app before: they have met the welcome note,
    // and they left a note behind to be carried on.
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      {'id': 'last', 'body': 'Milk', 'createdAt': 1000, 'updatedAt': 2000},
    ];
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    rates = RatesRepository(store);
    shortcuts = ShortcutPrefs(store);

    imageRequests = [];
  });

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    stubLaunchIntent(null, respond: false);
  });

  testWidgets('a Capture tap opens the camera over the note it landed in', (
    tester,
  ) async {
    await pumpLaunch(tester, action: 'capture');

    expect(imageRequests, ['camera']);
    // Over the note that was already there. A note per tap would shred a
    // notebook into fragments, and Capture is no more a new note than Write.
    expect(notes.notes, hasLength(1));
    expect(notes.notes.single.id, 'last');
    expect(find.byType(NoteEditor), findsOneWidget);
  });

  testWidgets('a Write tap opens the note and asks for nothing else', (
    tester,
  ) async {
    await pumpLaunch(tester, action: 'continueWriting');

    expect(imageRequests, isEmpty);
    expect(notes.notes.single.id, 'last');
  });

  testWidgets('a widget targets the fixed startup note when one is chosen', (
    tester,
  ) async {
    store.data['notes.v1'] = [
      {
        'id': 'recent',
        'body': 'Recently edited',
        'createdAt': 3000,
        'updatedAt': 4000,
      },
      {
        'id': 'inbox',
        'body': 'Widget inbox',
        'createdAt': 1000,
        'updatedAt': 2000,
      },
    ];
    store.data['defaultNote.v1'] = 'inbox';

    await pumpLaunch(tester, action: 'continueWriting');

    final editor = tester.widget<NoteField>(noteField);
    expect(editor.controller.text, startsWith('Widget inbox'));
  });

  testWidgets('an ordinary launch opens no picker', (tester) async {
    await pumpLaunch(tester);

    expect(imageRequests, isEmpty);
  });

  testWidgets('a Dictate tap starts recording into the note it opened', (
    tester,
  ) async {
    // The recorder is a fake: the real one would want a microphone, and its
    // one-second ticker would keep `pumpAndSettle` waiting forever.
    final recorder = _SilentRecorder();
    final recording = VoiceRecordingController(
      recorder: recorder,
      tempDirectory: Directory.systemTemp,
    );
    addTearDown(recording.dispose);

    await pumpLaunch(tester, action: 'dictate', recording: recording);

    // Still the note that was already there. Dictate is no more a new note
    // than Write is.
    expect(notes.notes.single.id, 'last');
    expect(imageRequests, isEmpty);
    expect(recording.isRecording, isTrue);
    expect(recording.session!.noteId, 'last');
    expect(recorder.startedAt, endsWith('.m4a'));

    // Put the microphone down before the test ends: a live recording keeps a
    // one-second ticker, and flutter_test refuses to leave one pending.
    // Through `runAsync` because cancelling touches the filesystem, and real
    // I/O never completes inside the fake-async zone `testWidgets` runs in.
    await tester.runAsync(recording.cancel);
  });

  group('an answer that misses the launch deadline (KAP-148)', () {
    const late = Duration(milliseconds: 900);

    testWidgets('still starts Dictate in the note it opened', (tester) async {
      final recording = VoiceRecordingController(
        recorder: _SilentRecorder(),
        tempDirectory: Directory.systemTemp,
      );
      addTearDown(recording.dispose);

      await pumpLaunch(
        tester,
        action: 'dictate',
        recording: recording,
        answerAfter: late,
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(notes.notes.single.id, 'last');
      expect(recording.isRecording, isTrue);
      expect(recording.session!.noteId, 'last');
      await tester.runAsync(recording.cancel);
    });

    testWidgets('still opens the camera for Capture', (tester) async {
      await pumpLaunch(tester, action: 'capture', answerAfter: late);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(imageRequests, ['camera']);
    });

    testWidgets('a late Write leaves the open note as it is', (tester) async {
      await pumpLaunch(tester, action: 'continueWriting', answerAfter: late);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(notes.notes.single.id, 'last');
      expect(imageRequests, isEmpty);
    });
  });

  testWidgets('a Dictate tap with no microphone opens the note anyway', (
    tester,
  ) async {
    // Permission refused, or a platform with no recorder at all. The note is
    // still open at the end of itself, which is the part of dictating a
    // phone's own keyboard can finish.
    final recording = VoiceRecordingController(
      recorder: _SilentRecorder(permitted: false),
      tempDirectory: Directory.systemTemp,
    );
    addTearDown(recording.dispose);

    await pumpLaunch(tester, action: 'dictate', recording: recording);

    expect(notes.notes.single.id, 'last');
    expect(recording.isRecording, isFalse);
  });

  testWidgets('a Capture tap at an app already running still opens it', (
    tester,
  ) async {
    await pumpLaunch(tester);
    expect(imageRequests, isEmpty);

    // The tap arrives at a backgrounded app: Android hands the activity a new
    // intent, iOS hands the scene a URL, and both are held until the app is
    // asked — which it does on the way back to the foreground.
    stubLaunchIntent('capture');
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();

    expect(imageRequests, ['camera']);
    expect(notes.notes, hasLength(1));
  });

  // A library whose only note is the welcome note, untouched, counts as empty
  // for a widget tap: the welcome note is there to be read, so Write, Dictate
  // and Capture each start a note of their own instead of landing in it.
  for (final firstLaunch in [true, false]) {
    final who = firstLaunch ? 'a first launch' : 'a relaunch';

    void welcomeOnlyLibrary() {
      store = MemoryStore();
      if (!firstLaunch) {
        store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
        store.data['notes.v1'] = [
          {
            'id': 'welcome',
            'body': welcomeNoteBody,
            'createdAt': 1000,
            'updatedAt': 1000,
          },
        ];
      }
      notes = NotesStore(store);
      prefs = LayoutPrefs(store);
      rates = RatesRepository(store);
      shortcuts = ShortcutPrefs(store);
    }

    /// The first-run steps, done before the tap. A tap while they are up
    /// leaves them up and waits: see 'what stays over the page'.
    void finishedSteps() {
      if (firstLaunch) store.data[Onboarding.setupKey] = true;
    }

    Note welcomeNote() =>
        notes.notes.singleWhere((note) => note.body == welcomeNoteBody);

    Note newNote() =>
        notes.notes.singleWhere((note) => note.body != welcomeNoteBody);

    void expectWelcomeLeftAlone(WidgetTester tester) {
      expect(notes.notes, hasLength(2));
      expect(welcomeNote().body, welcomeNoteBody);
      expect(
        tester.widget<NoteField>(noteField).controller.text,
        isNot(contains('Welcome to Kapy Notes')),
        reason: 'the note on the page is the new one',
      );
      expect(newNote().isEmpty, isTrue);
    }

    Future<void> resumeWith(WidgetTester tester, String action) async {
      stubLaunchIntent(action);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    VoiceRecordingController dictation() {
      final recording = VoiceRecordingController(
        recorder: _SilentRecorder(),
        tempDirectory: Directory.systemTemp,
      );
      addTearDown(recording.dispose);
      return recording;
    }

    for (final warm in [false, true]) {
      final how = warm ? 'tapped while the app is open' : 'cold';

      testWidgets('Dictate on $who with only the welcome note, $how, records '
          'into a new note', (tester) async {
        welcomeOnlyLibrary();
        final recording = dictation();

        if (warm) {
          finishedSteps();
          await pumpLaunch(tester, recording: recording);
          await resumeWith(tester, 'dictate');
        } else {
          await pumpLaunch(tester, action: 'dictate', recording: recording);
        }

        expectWelcomeLeftAlone(tester);
        expect(recording.isRecording, isTrue);
        expect(recording.session!.noteId, newNote().id);
        await tester.runAsync(recording.cancel);
      });

      testWidgets('Capture on $who with only the welcome note, $how, opens '
          'the camera over a new note', (tester) async {
        welcomeOnlyLibrary();

        if (warm) {
          finishedSteps();
          await pumpLaunch(tester);
          await resumeWith(tester, 'capture');
        } else {
          await pumpLaunch(tester, action: 'capture');
        }

        expect(imageRequests, ['camera']);
        expectWelcomeLeftAlone(tester);
      });

      testWidgets('Write on $who with only the welcome note, $how, opens a '
          'new note', (tester) async {
        welcomeOnlyLibrary();

        if (warm) {
          finishedSteps();
          await pumpLaunch(tester);
          await resumeWith(tester, 'continueWriting');
        } else {
          await pumpLaunch(tester, action: 'continueWriting');
        }

        expect(imageRequests, isEmpty);
        expectWelcomeLeftAlone(tester);
      });
    }

    testWidgets('an ordinary resume of $who with only the welcome note makes '
        'no new note', (tester) async {
      welcomeOnlyLibrary();

      await pumpLaunch(tester);
      await resumeWith(tester, 'open');

      expect(notes.notes, hasLength(1));
      expect(notes.notes.single.body, welcomeNoteBody);
      expect(imageRequests, isEmpty);
    });
  }

  testWidgets('a welcome note that has been edited is a real note, and Dictate '
      'carries on in it', (tester) async {
    store.data['notes.v1'] = [
      {
        'id': 'welcome',
        'body': '${welcomeNoteBody}Mine.',
        'createdAt': 1000,
        'updatedAt': 2000,
      },
    ];
    notes = NotesStore(store);
    final recording = VoiceRecordingController(
      recorder: _SilentRecorder(),
      tempDirectory: Directory.systemTemp,
    );
    addTearDown(recording.dispose);

    await pumpLaunch(tester, action: 'dictate', recording: recording);

    expect(notes.notes.single.id, 'welcome');
    expect(recording.session!.noteId, 'welcome');
    await tester.runAsync(recording.cancel);
  });

  // A new day opens on its own page, with no note in front until something
  // is written on it, and Sanjay's Dictate tap landed there and did nothing
  // (KAP-891). A tap carries on the last note whatever the day.
  group('the first tap of a new day', () {
    late DateTime now;

    setUp(() {
      now = DateTime(2026, 12, 15, 12);
      store.data['notes.v1'] = [
        {
          'id': 'last',
          'body': 'Milk',
          'createdAt': DateTime(2026, 12, 15, 9).millisecondsSinceEpoch,
          'updatedAt': DateTime(2026, 12, 15, 10).millisecondsSinceEpoch,
        },
      ];
      notes = NotesStore(store, now: () => now);
    });

    /// The app as it was left yesterday, then gone: what it saved is what
    /// the next launch starts from.
    Future<void> usedYesterday(WidgetTester tester) async {
      await pumpLaunch(tester);
      expect(tester.widget<NoteField>(noteField).controller.text, 'Milk');
      await tester.pumpWidget(const SizedBox());
      notes = NotesStore(store, now: () => now);
      prefs = LayoutPrefs(store);
      rates = RatesRepository(store);
      shortcuts = ShortcutPrefs(store);
    }

    /// Yesterday's app, left running behind other apps overnight, and the
    /// tap that brings it back today.
    Future<void> resumeToday(WidgetTester tester, String action) async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      now = DateTime(2026, 12, 16, 9);
      stubLaunchIntent(action);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      for (final warm in [false, true]) {
        final how =
            '${warm ? 'tapped at an app left open' : 'cold'} on '
            '${platform.name}';

        Future<void> tapToday(
          WidgetTester tester,
          String action, {
          VoiceRecordingController? recording,
        }) async {
          AppPlatform.debugTargetPlatformOverride = platform;
          if (warm) {
            await pumpLaunch(tester, recording: recording);
            await resumeToday(tester, action);
          } else {
            await usedYesterday(tester);
            now = DateTime(2026, 12, 16, 9);
            await pumpLaunch(tester, action: action, recording: recording);
          }
        }

        testWidgets('Dictate, $how, records into the last note', (
          tester,
        ) async {
          final recording = VoiceRecordingController(
            recorder: _SilentRecorder(),
            tempDirectory: Directory.systemTemp,
          );
          addTearDown(recording.dispose);

          await tapToday(tester, 'dictate', recording: recording);

          expect(recording.isRecording, isTrue);
          expect(recording.session!.noteId, 'last');
          expect(notes.notes.single.id, 'last');
          expect(
            tester.widget<NoteField>(noteField).controller.text,
            startsWith('Milk'),
          );
          await tester.runAsync(recording.cancel);
        });

        testWidgets('Capture, $how, opens the camera over the last note', (
          tester,
        ) async {
          await tapToday(tester, 'capture');

          expect(imageRequests, ['camera']);
          expect(notes.notes.single.id, 'last');
          expect(
            tester.widget<NoteField>(noteField).controller.text,
            startsWith('Milk'),
          );
        });

        testWidgets('Write, $how, opens the last note', (tester) async {
          await tapToday(tester, 'continueWriting');

          expect(notes.notes.single.id, 'last');
          expect(
            tester.widget<NoteField>(noteField).controller.text,
            startsWith('Milk'),
          );
          expect(imageRequests, isEmpty);
        });
      }
    }

    // Setup left unfinished yesterday comes back today, over the day's own
    // page: Write still gets the last note ready behind it, and Dictate
    // waits for another tap.
    for (final action in ['continueWriting', 'dictate']) {
      testWidgets('$action over the first-run steps gets the last note ready '
          'behind them only for Write', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        store.data[Onboarding.setupKey] = false;
        final recording = VoiceRecordingController(
          recorder: _SilentRecorder(),
          tempDirectory: Directory.systemTemp,
        );
        addTearDown(recording.dispose);
        await usedYesterday(tester);
        now = DateTime(2026, 12, 16, 9);
        await pumpLaunch(tester, recording: recording);
        expect(find.byType(OnboardingFlow), findsOneWidget);
        expect(noteField, findsNothing, reason: "today's own page");

        await resumeToday(tester, action);

        expect(find.byType(OnboardingFlow), findsOneWidget);
        expect(recording.isRecording, isFalse);
        if (action == 'continueWriting') {
          expect(
            tester.widget<NoteField>(noteField).controller.text,
            startsWith('Milk'),
          );
        } else {
          expect(noteField, findsNothing);
          expect(
            find.text('Finish this first, then tap Dictate again'),
            findsOneWidget,
          );
        }
      });
    }

    testWidgets('with nothing left to carry on, the tap starts a note', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      final recording = VoiceRecordingController(
        recorder: _SilentRecorder(),
        tempDirectory: Directory.systemTemp,
      );
      addTearDown(recording.dispose);
      await pumpLaunch(tester, recording: recording);
      notes.archive('last');
      await resumeToday(tester, 'dictate');

      expect(recording.isRecording, isTrue);
      expect(notes.notes.single.id, isNot('last'));
      expect(recording.session!.noteId, notes.notes.single.id);
      await tester.runAsync(recording.cancel);
    });
  });

  // Android's search is a page of its own over the note, as the camera is:
  // a page the person leaves with Back, so a tap takes it away like a sheet.
  for (final action in ['continueWriting', 'dictate', 'capture']) {
    testWidgets('a $action tap takes away a full-screen page over the note', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final recording = VoiceRecordingController(
        recorder: _SilentRecorder(),
        tempDirectory: Directory.systemTemp,
      );
      addTearDown(recording.dispose);
      await pumpLaunch(tester, recording: recording);
      unawaited(
        Navigator.of(tester.element(noteField), rootNavigator: true).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => const Scaffold(body: Text('Search page')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Search page'), findsOneWidget);

      stubLaunchIntent(action);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();

      expect(find.text('Search page'), findsNothing);
      expect(noteField.hitTestable(), findsOneWidget);
      expect(recording.isRecording, action == 'dictate');
      expect(imageRequests, action == 'capture' ? ['camera'] : isEmpty);
      if (recording.isRecording) await tester.runAsync(recording.cancel);
    });
  }

  // A dialog busy with something, such as a passphrase being changed, holds
  // Back off while it works: a tap leaves it to finish.
  // A phone has no shortcut, and a Dictate tap with no note to carry on
  // opens a new one before it records, as Write does, so no recording there
  // starts without a note of its own: Discard leaves the reader where a
  // silent Stop does, in the note the tap opened.
  group('Discard on a phone, after a Dictate tap with no note to carry on '
      '(KAP-978)', () {
    for (final discard in [false, true]) {
      final ending = discard ? 'Discard' : 'a silent Stop';
      testWidgets('$ending leaves the note the tap opened on screen', (
        tester,
      ) async {
        store.data['notes.v1'] = <Object?>[];
        final temp = Directory.systemTemp.createTempSync('kapy-phone-discard');
        addTearDown(() => temp.deleteSync(recursive: true));
        notes = NotesStore(store, blobs: BlobStore(directory: temp));
        final recorder = FakeVoiceRecorder(writesFile: false);
        final recording = VoiceRecordingController(
          recorder: recorder,
          tempDirectory: temp,
        );
        addTearDown(recording.dispose);

        Future<void> until(bool Function() done) async {
          for (var wait = 0; wait < 100 && !done(); wait++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await pumpLaunch(
          tester,
          action: 'dictate',
          recording: recording,
          settle: false,
        );
        await until(() => recording.isRecording);
        final opened = notes.notes.single.id;
        expect(recording.session?.noteId, opened);
        for (var tenth = 0; tenth < 100; tenth++) {
          recorder.amplitudes.add(-160);
          await tester.pump(const Duration(milliseconds: 100));
        }
        Toast.debugTimeUp();
        await tester.pumpAndSettle();
        if (discard) {
          await tester.tap(
            find.byKey(const ValueKey('recording-discard-silent')),
          );
        } else {
          await tester.tap(find.byKey(const ValueKey('recording-stop')));
        }
        final told = find.text('Nothing saved: the microphone was silent');
        await until(
          () =>
              !recording.isRecording &&
              temp.listSync().whereType<File>().isEmpty &&
              (discard || told.evaluate().isNotEmpty),
        );
        await tester.pumpAndSettle();

        expect(recording.isRecording, isFalse);
        expect(notes.notes.single.id, opened);
        expect(notes.notes.single.attachments, isEmpty);
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(find.byKey(const ValueKey('note-back')), findsOneWidget);
        expect(told, discard ? findsNothing : findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
      });
    }
  });

  testWidgets('a dictate tap leaves a dialog that is busy', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    final recording = VoiceRecordingController(
      recorder: _SilentRecorder(),
      tempDirectory: Directory.systemTemp,
    );
    addTearDown(recording.dispose);
    await pumpLaunch(tester, recording: recording);
    unawaited(
      showDialog<void>(
        context: tester.element(noteField),
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(title: Text('Changing your passphrase')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    stubLaunchIntent('dictate');
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();

    expect(find.text('Changing your passphrase'), findsOneWidget);
    expect(recording.isRecording, isFalse);
  });

  // Settings left open on a phone stayed over the note after a tap: Write
  // never reached it, and Dictate recorded out of sight (KAP-891).
  for (final action in ['continueWriting', 'dictate', 'capture']) {
    testWidgets('a $action tap takes away Settings left open over the note', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      final recording = VoiceRecordingController(
        recorder: _SilentRecorder(),
        tempDirectory: Directory.systemTemp,
      );
      addTearDown(recording.dispose);
      await pumpLaunch(tester, recording: recording);
      await showNotesList(tester);
      await tester.tap(find.byKey(const ValueKey('phone-account')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-sheet')), findsOneWidget);

      stubLaunchIntent(action);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('settings-sheet')), findsNothing);
      expect(noteField.hitTestable(), findsOneWidget);
      expect(recording.isRecording, action == 'dictate');
      expect(imageRequests, action == 'capture' ? ['camera'] : isEmpty);
      if (recording.isRecording) await tester.runAsync(recording.cancel);
    });
  }

  // Call Kapy, New note, New voice note, New task and Take a photo. Each
  // makes its own note, a task, or a talk, and none of them carries on the
  // note that was already open. A cold start asks on the way up; a warm one
  // asks again as the app comes back.
  group('a shortcut that does not carry on the last note', () {
    VoiceRecordingController dictation({bool permitted = true}) {
      final recording = VoiceRecordingController(
        recorder: _SilentRecorder(permitted: permitted),
        tempDirectory: Directory.systemTemp,
      );
      addTearDown(recording.dispose);
      return recording;
    }

    Future<void> resumeWith(WidgetTester tester, String action) async {
      stubLaunchIntent(action);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    void expectMilkLeftAlone() {
      expect(notes.byId('last')!.body, 'Milk');
    }

    Note madeNote() => notes.notes.singleWhere((note) => note.id != 'last');

    void expectOwnNote(WidgetTester tester) {
      expect(notes.notes, hasLength(2));
      expectMilkLeftAlone();
      expect(madeNote().isBlank, isTrue);
      expect(
        tester.widget<NoteField>(noteField).controller.text,
        isNot(contains('Milk')),
        reason: 'the note on the page is the new one',
      );
    }

    Future<void> stop(
      WidgetTester tester,
      VoiceRecordingController recording,
    ) async {
      await tester.runAsync(recording.cancel);
    }

    testWidgets(
      'a cold Call Kapy says talking isn’t ready, and makes no note',
      (tester) async {
        await pumpLaunch(tester, action: 'call');

        expect(notes.notes.single.id, 'last');
        expectMilkLeftAlone();
        expect(imageRequests, isEmpty);
        expect(find.text('Talking isn’t ready yet'), findsOneWidget);
      },
    );

    testWidgets(
      'a warm Call Kapy says talking isn’t ready, and makes no note',
      (tester) async {
        await pumpLaunch(tester);
        expect(notes.notes.single.id, 'last');

        await resumeWith(tester, 'call');

        expect(notes.notes.single.id, 'last');
        expectMilkLeftAlone();
        expect(find.text('Talking isn’t ready yet'), findsOneWidget);
      },
    );

    testWidgets('a cold New note starts a blank one, not the last', (
      tester,
    ) async {
      await pumpLaunch(tester, action: 'newNote');

      expectOwnNote(tester);
      expect(imageRequests, isEmpty);
    });

    testWidgets('a warm New note starts a blank one, not the last', (
      tester,
    ) async {
      await pumpLaunch(tester);
      expect(notes.notes.single.id, 'last');

      await resumeWith(tester, 'newNote');

      expectOwnNote(tester);
    });

    testWidgets('a cold New voice note records into a new note, not the last', (
      tester,
    ) async {
      final recording = dictation();

      await pumpLaunch(tester, action: 'newVoiceNote', recording: recording);

      expectOwnNote(tester);
      expect(recording.isRecording, isTrue);
      expect(recording.session!.noteId, madeNote().id);
      expect(imageRequests, isEmpty);
      await stop(tester, recording);
    });

    testWidgets('a warm New voice note records into a new note, not the last', (
      tester,
    ) async {
      final recording = dictation();
      await pumpLaunch(tester, recording: recording);
      expect(recording.isRecording, isFalse);

      await resumeWith(tester, 'newVoiceNote');

      expectOwnNote(tester);
      expect(recording.isRecording, isTrue);
      expect(recording.session!.noteId, madeNote().id);
      await stop(tester, recording);
    });

    testWidgets('a New voice note with no microphone still makes the note', (
      tester,
    ) async {
      final recording = dictation(permitted: false);

      await pumpLaunch(tester, action: 'newVoiceNote', recording: recording);

      expectOwnNote(tester);
      expect(recording.isRecording, isFalse);
    });

    testWidgets('a cold New task says Tasks aren’t here when they are out', (
      tester,
    ) async {
      await pumpLaunch(tester, action: 'newTask');

      expect(notes.notes.single.id, 'last');
      expectMilkLeftAlone();
      expect(find.text('Tasks aren’t here'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-tasks-turn')), findsNothing);
    });

    testWidgets('a warm New task says Tasks aren’t here when they are out', (
      tester,
    ) async {
      await pumpLaunch(tester);

      await resumeWith(tester, 'newTask');

      expect(notes.notes.single.id, 'last');
      expect(find.text('Tasks aren’t here'), findsOneWidget);
    });

    testWidgets('a cold New task opens Tasks, ready to add one', (
      tester,
    ) async {
      final library = TaskLibrary(notes: notes, store: store);
      addTearDown(library.dispose);

      await pumpLaunch(tester, action: 'newTask', tasks: library);

      expect(notes.notes.single.id, 'last');
      expectMilkLeftAlone();
      expect(find.byKey(const ValueKey('phone-tasks-turn')), findsOneWidget);
      expect(find.text('Tasks aren’t here'), findsNothing);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('tasks-add-field')),
      );
      expect(field.focusNode!.hasFocus, isTrue);
    });

    testWidgets('a warm New task opens Tasks, ready to add one', (
      tester,
    ) async {
      final library = TaskLibrary(notes: notes, store: store);
      addTearDown(library.dispose);
      await pumpLaunch(tester, tasks: library);
      expect(find.byKey(const ValueKey('phone-tasks-turn')), findsNothing);

      await resumeWith(tester, 'newTask');

      expect(notes.notes.single.id, 'last');
      expect(find.byKey(const ValueKey('phone-tasks-turn')), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('tasks-add-field')),
      );
      expect(field.focusNode!.hasFocus, isTrue);
    });

    testWidgets('a cold Take a photo opens the camera over a new note', (
      tester,
    ) async {
      await pumpLaunch(tester, action: 'takePhoto');

      expectOwnNote(tester);
      expect(imageRequests, ['camera']);
    });

    testWidgets('a warm Take a photo opens the camera over a new note', (
      tester,
    ) async {
      await pumpLaunch(tester);
      expect(imageRequests, isEmpty);

      await resumeWith(tester, 'takePhoto');

      expectOwnNote(tester);
      expect(imageRequests, ['camera']);
    });
  });

  // A tap closes what is over the page, but never what was built not to
  // close or what somebody is typing in. What stays keeps them on it, and
  // Dictate and Capture wait for another tap rather than run behind it
  // (KAP-891).
  group('what stays over the page', () {
    late VoiceRecordingController recording;

    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    });

    VoiceRecordingController dictation(WidgetTester tester) {
      recording = VoiceRecordingController(
        recorder: _SilentRecorder(),
        tempDirectory: Directory.systemTemp,
      );
      addTearDown(recording.dispose);
      return recording;
    }

    Future<void> tap(WidgetTester tester, String action) async {
      stubLaunchIntent(action);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    /// The toast a dropped action says, and Write never needs.
    void expectToldToTapAgain(String action) {
      final name = switch (action) {
        'dictate' => 'Dictate',
        'capture' => 'Capture',
        'call' => 'Call Kapy',
        'newNote' => 'New note',
        'newVoiceNote' => 'New voice note',
        'newTask' => 'New task',
        'takePhoto' => 'Take a photo',
        _ => null,
      };
      expect(
        find.textContaining('then tap'),
        name == null ? findsNothing : findsOneWidget,
      );
      if (name != null) {
        expect(
          find.text('Finish this first, then tap $name again'),
          findsOneWidget,
        );
      }
    }

    BuildContext home(WidgetTester tester) =>
        tester.element(find.byType(HomePage));

    for (final action in ['dictate', 'capture', 'continueWriting']) {
      testWidgets('a $action tap leaves the first-run steps up and unfinished, '
          'and starts nothing behind them', (tester) async {
        store = MemoryStore();
        notes = NotesStore(store);
        prefs = LayoutPrefs(store);
        rates = RatesRepository(store);
        shortcuts = ShortcutPrefs(store);
        await pumpLaunch(tester, recording: dictation(tester));
        expect(find.byType(OnboardingFlow), findsOneWidget);

        await tap(tester, action);

        expect(find.byType(OnboardingFlow), findsOneWidget);
        expect(Onboarding(store).setupDue, isTrue);
        expect(recording.isRecording, isFalse);
        expect(imageRequests, isEmpty);
        expectToldToTapAgain(action);
      });
    }

    for (final action in [
      'call',
      'newNote',
      'newVoiceNote',
      'newTask',
      'takePhoto',
    ]) {
      testWidgets(
        'a $action tap leaves the first-run steps up, and starts nothing behind them',
        (tester) async {
          store = MemoryStore();
          notes = NotesStore(store);
          prefs = LayoutPrefs(store);
          rates = RatesRepository(store);
          shortcuts = ShortcutPrefs(store);
          await pumpLaunch(tester, recording: dictation(tester));
          expect(find.byType(OnboardingFlow), findsOneWidget);
          final before = notes.notes.length;

          await tap(tester, action);

          expect(find.byType(OnboardingFlow), findsOneWidget);
          expect(Onboarding(store).setupDue, isTrue);
          expect(notes.notes, hasLength(before));
          expect(recording.isRecording, isFalse);
          expect(imageRequests, isEmpty);
          expectToldToTapAgain(action);
        },
      );
    }

    for (final action in ['dictate', 'capture']) {
      testWidgets('a $action tap leaves a recovery key dialog up, and starts '
          'nothing behind it', (tester) async {
        final account = await sync.signedIn(tester, FakeAuth());
        await pumpLaunch(tester, recording: dictation(tester));
        unawaited(showRestoreDialog(home(tester), account));
        await tester.pumpAndSettle();
        final dialog = find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_RestoreDialog',
        );
        expect(dialog, findsOneWidget);

        await tap(tester, action);

        expect(dialog, findsOneWidget);
        expect(recording.isRecording, isFalse);
        expect(imageRequests, isEmpty);
        expectToldToTapAgain(action);
      });
    }

    for (final action in ['dictate', 'capture', 'continueWriting']) {
      testWidgets('a $action tap leaves a half-typed password as it is, and '
          'starts nothing behind it', (tester) async {
        final account = await sync.signedIn(tester, FakeAuth());
        await pumpLaunch(tester, recording: dictation(tester));
        unawaited(
          showTouchSheet<void>(
            home(tester),
            builder: (_) => Material(child: PasswordRow(account: account)),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('password')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Send code'));
        await tester.pumpAndSettle();
        final password = find.byKey(const ValueKey('new-password'));
        await tester.enterText(password, 'a new pass');
        await tester.pumpAndSettle();

        await tap(tester, action);

        final field = tester.widget<EditableText>(
          find.descendant(of: password, matching: find.byType(EditableText)),
        );
        expect(field.controller.text, 'a new pass');
        expect(
          field.focusNode.hasFocus,
          isTrue,
          reason: 'Write leaves the keyboard where it is',
        );
        expect(recording.isRecording, isFalse);
        expect(imageRequests, isEmpty);
        expectToldToTapAgain(action);
      });
    }

    testWidgets('a sheet with nothing typed in it still goes', (tester) async {
      final account = await sync.signedIn(tester, FakeAuth());
      await pumpLaunch(tester, recording: dictation(tester));
      unawaited(
        showTouchSheet<void>(
          home(tester),
          builder: (_) => Material(child: PasswordRow(account: account)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PasswordRow), findsOneWidget);

      await tap(tester, 'dictate');

      expect(find.byType(PasswordRow), findsNothing);
      expect(recording.isRecording, isTrue);
      await tester.runAsync(recording.cancel);
    });
  });

  testWidgets('an interrupted library return does not reopen Capture', (
    tester,
  ) async {
    store.data['pendingImageNote.v1'] = 'last';

    await pumpLaunch(
      tester,
      action: 'capture',
      lostImageRetriever: () async => const LostImageRecovery(),
    );

    expect(imageRequests, isEmpty);
    expect(store.data['pendingImageNote.v1'], isNull);
    expect(notes.notes.single.id, 'last');
  });

  testWidgets('a Photos choice made while Android killed the app lands in '
      'its note', (tester) async {
    final folder = await tester.runAsync(
      () => Directory.systemTemp.createTemp('kapy_lost_photo_'),
    );
    addTearDown(() => folder!.delete(recursive: true));
    final picker = _KilledPicker();
    final platform = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = picker;
    addTearDown(() => ImagePickerPlatform.instance = platform);
    notes = NotesStore(store, blobs: BlobStore(directory: folder!));

    await pumpLaunch(tester, action: 'continueWriting');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('format-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attach-photos')));
    await tester.pump();
    expect(picker.opened, 1);

    // Android reclaims the process while its library is in front. All that
    // survives is what was saved before the camera opened.
    final saved = Map.of(store.data);
    expect(saved['pendingImageNote.v1'], 'last');
    await tester.pumpWidget(const SizedBox());
    store = MemoryStore()..data.addAll(saved);
    notes = NotesStore(store, blobs: BlobStore(directory: folder));
    prefs = LayoutPrefs(store);
    rates = RatesRepository(store);
    shortcuts = ShortcutPrefs(store);
    final photo = img.Image(width: 32, height: 24, numChannels: 3);
    picker.lost = XFile.fromData(
      Uint8List.fromList(img.encodePng(photo, level: 1)),
      name: 'photo.png',
      mimeType: 'image/png',
    );

    await pumpLaunch(tester, action: 'capture', settle: false);
    for (var i = 0; i < 100 && notes.byId('last')!.attachments.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 5));

    expect(picker.opened, 1, reason: 'the returning photo does not reopen it');
    expect(imageRequests, isEmpty, reason: 'nor does it open the camera');
    expect(notes.notes.single.id, 'last');
    expect(notes.byId('last')!.attachments, hasLength(1));
    expect(store.data['pendingImageNote.v1'], isNull);
  });
}

/// A photo library Android never returns from: the process dies while it is
/// open, and the photo waits in image_picker's lost-data store for the next
/// launch.
class _KilledPicker extends ImagePickerPlatform
    with MockPlatformInterfaceMixin {
  int opened = 0;
  XFile? lost;

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) {
    opened++;
    return Completer<List<XFile>>().future;
  }

  @override
  Future<LostDataResponse> getLostData() async {
    final file = lost;
    lost = null;
    return file == null
        ? LostDataResponse.empty()
        : LostDataResponse(file: file, files: [file], type: RetrieveType.image);
  }
}

/// A recorder with no microphone behind it, and no ticker worth waiting on.
class _SilentRecorder implements VoiceRecorderBackend {
  _SilentRecorder({this.permitted = true});

  final bool permitted;
  String? startedAt;

  final _amplitude = StreamController<double>.broadcast();
  final _paused = StreamController<bool>.broadcast();

  @override
  Future<bool> hasPermission() async => permitted;

  @override
  Future<bool> hasMicrophone() async => true;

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
