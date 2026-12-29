import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/core/deep_links.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/notebook_tree.dart' show NotebookTree;
import 'package:kapy_notes/ui/spaces_rail.dart' show PhoneSpaces, PhoneTab;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'audio/voice_recording_controller_test.dart' show FakeVoiceRecorder;
import 'test_fonts.dart';

final _now = DateTime(2025, 11, 19, 9, 41);
const _iPhone = Size(393, 852);
const _iPad = Size(1024, 1366);

late MemoryStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late FolderStore folders;
late TaskLibrary tasks;
late DeepLinks links;

final _panel = find.byKey(const ValueKey('sidebar-panel'));
final _noteBack = find.byKey(const ValueKey('note-back'));
final _notebooks = Uri.parse('kapynotes://notebooks');

Map<String, Object?> _note(String id, String body) => {
  'id': id,
  'body': body,
  'createdAt': _now.millisecondsSinceEpoch,
  'updatedAt': _now.millisecondsSinceEpoch,
};

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The app at [size], with [links] for its links. On a phone the page of
/// the note it opens on is closed unless [keepNote].
Future<void> _pump(
  WidgetTester tester, {
  Size size = _iPhone,
  bool keepNote = false,
  VoiceRecordingController? recording,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await notes.load();
  prefs.load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: ShortcutPrefs(store)..load(),
      tags: TagStore(store, now: () => _now),
      folders: folders,
      tasks: tasks,
      deepLinks: links,
      recording: recording,
    ),
  );
  await tester.runAsync(tasks.reconcileNow);
  await tester.pumpAndSettle();
  if (!keepNote && _noteBack.evaluate().isNotEmpty) {
    await _tap(tester, _noteBack);
  }
}

Future<void> _open(WidgetTester tester, Uri uri) async {
  links.offer(uri);
  await tester.pumpAndSettle();
}

Future<void> _closeSidebar(WidgetTester tester) async {
  await tester.tapAt(const Offset(380, 400));
  await tester.pumpAndSettle();
}

PhoneTab _lit(WidgetTester tester) =>
    tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab;

void main() {
  setUpAll(loadTestFonts);

  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      _note('groceries', 'Groceries\nOat milk'),
      _note('lisbon', 'Lisbon\nFlights'),
    ];
    notes = NotesStore(store, now: () => _now);
    prefs = LayoutPrefs(store);
    folders = FolderStore(store, now: () => _now);
    await folders.load();
    final trips = folders.create('Trips')!;
    folders.file(['lisbon'], trips.id);
    tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => _now,
    );
    links = DeepLinks(const Stream.empty());
  });

  tearDown(() {
    links.dispose();
    AppPlatform.debugTargetPlatformOverride = null;
  });

  group('kapynotes://notebooks on an iPhone', () {
    testWidgets('with the app open, opens the sidebar ☰ opens, over Notes', (
      tester,
    ) async {
      await _pump(tester);
      expect(_panel, findsNothing);

      await _open(tester, _notebooks);
      expect(_panel, findsOneWidget);
      expect(_lit(tester), PhoneTab.notes);
      expect(links.place, isNull);
    });

    testWidgets('from Tasks, goes to Notes and opens the sidebar over it', (
      tester,
    ) async {
      await _pump(tester);
      await _tap(tester, find.byKey(const ValueKey('bar-tasks')));
      expect(_lit(tester), PhoneTab.tasks);

      await _open(tester, _notebooks);
      expect(_lit(tester), PhoneTab.notes);
      expect(_panel, findsOneWidget);
    });

    testWidgets('with a note open, the note stays open under it, as it was', (
      tester,
    ) async {
      await _pump(tester, keepNote: true);
      expect(_noteBack, findsOneWidget);
      final before = notes.notes.map((note) => (note.id, note.body)).toList();

      await _open(tester, _notebooks);
      expect(_panel, findsOneWidget);
      expect(_noteBack, findsOneWidget);

      await _closeSidebar(tester);
      expect(_noteBack, findsOneWidget);
      expect(notes.notes.map((note) => (note.id, note.body)).toList(), before);
    });

    testWidgets('a voice note being recorded goes on recording', (
      tester,
    ) async {
      final temp = Directory.systemTemp.createTempSync('kapy-link');
      addTearDown(() => temp.deleteSync(recursive: true));
      final recording = VoiceRecordingController(
        recorder: FakeVoiceRecorder(writesFile: false),
        tempDirectory: temp,
      );
      addTearDown(recording.dispose);
      await _pump(tester, keepNote: true, recording: recording);
      expect(await recording.start(noteId: 'groceries'), isTrue);
      await tester.pump(const Duration(milliseconds: 500));

      links.offer(_notebooks);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(_panel, findsOneWidget);
      expect(_noteBack, findsOneWidget);
      expect(recording.isRecording, isTrue);

      await tester.runAsync(recording.cancel);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('the same link twice within a few seconds acts once', (
      tester,
    ) async {
      await _pump(tester);
      await _open(tester, _notebooks);
      expect(_panel, findsOneWidget);
      await _closeSidebar(tester);
      expect(_panel, findsNothing);

      await _open(tester, _notebooks);
      expect(_panel, findsNothing);
      expect(links.place, isNull);
    });

    testWidgets('any other kapynotes:// link still does nothing', (
      tester,
    ) async {
      await _pump(tester);
      for (final other in [
        'kapynotes://calendar',
        'kapynotes://record',
        'kapynotes://notebooks/trips',
        'kapynotes://notebooks?id=trips',
        'https://kapynotes.com/notebooks',
      ]) {
        await _open(tester, Uri.parse(other));
        expect(_panel, findsNothing, reason: other);
        expect(links.place, isNull, reason: other);
      }
    });
  });

  group('kapynotes://notebooks on an iPad', () {
    testWidgets('opens Notebooks as the rail does: the tree beside the page', (
      tester,
    ) async {
      await _pump(tester, size: _iPad);
      expect(prefs.foldersShown, isFalse);
      expect(find.byType(NotebookTree), findsNothing);

      await _open(tester, _notebooks);
      expect(prefs.foldersShown, isTrue);
      expect(find.byType(NotebookTree), findsOneWidget);
      expect(links.place, isNull);
    });

    testWidgets('the same link twice within a few seconds acts once', (
      tester,
    ) async {
      await _pump(tester, size: _iPad);
      await _open(tester, _notebooks);
      prefs.foldersShown = false;
      await tester.pumpAndSettle();

      await _open(tester, _notebooks);
      expect(prefs.foldersShown, isFalse);
    });
  });

  for (final (device, size) in [('iPhone', _iPhone), ('iPad', _iPad)]) {
    bool shown() => size == _iPhone
        ? _panel.evaluate().isNotEmpty
        : prefs.foldersShown && find.byType(NotebookTree).evaluate().isNotEmpty;

    testWidgets('on an $device with the app closed, the link it opened with '
        'is acted on once the page is up', (tester) async {
      links.offer(_notebooks);
      await _pump(tester, size: size, keepNote: true);
      expect(shown(), isTrue);
      expect(links.place, isNull);
    });

    testWidgets('on an $device on a very first start it waits behind the '
        'welcome pages, then opens', (tester) async {
      store.data[Onboarding.setupKey] = false;
      links.offer(_notebooks);
      await _pump(tester, size: size, keepNote: true);
      final skip = find.byKey(const ValueKey('onboarding-skip'));
      expect(skip, findsOneWidget);
      expect(shown(), isFalse);
      expect(links.place, AppPlace.notebooks);

      while (skip.evaluate().isNotEmpty) {
        await _tap(tester, skip);
      }
      expect(shown(), isTrue);
      expect(links.place, isNull);
    });
  }

  test('a notebooks link is a place, and others are not', () {
    expect(AppPlace.of(Uri.parse('kapynotes://notebooks')), AppPlace.notebooks);
    expect(
      AppPlace.of(Uri.parse('kapynotes://notebooks/')),
      AppPlace.notebooks,
    );
    expect(AppPlace.of(Uri.parse('kapynotes://write')), isNull);
    expect(AppPlace.of(Uri.parse('other://notebooks')), isNull);
  });
}
