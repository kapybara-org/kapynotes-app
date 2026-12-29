import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';
import 'package:kapy_notes/sync/account_removal.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../calendar/calendar_fakes.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'zoom.exe', name: 'Zoom Meetings');
const _panel = MethodChannel('kapynotes/meeting_control');

class _Audio extends FakeMeetingAudio implements PlatformMeetingAudio {
  @override
  Future<bool> microphoneRefused() async => false;

  @override
  Future<Uint8List?> appIcon(String bundleId) async => null;
}

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.root, this.temporary);

  final Directory root;
  final Directory temporary;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;

  @override
  Future<String?> getTemporaryPath() async => temporary.path;
}

/// Makes [folder] and what it holds look written an hour ago, past the
/// half hour [MeetingFolder.sweepUnowned] leaves a recording to settle.
Future<void> _settle(Directory folder) async {
  final then = DateTime.now().subtract(const Duration(hours: 1));
  for (final file in folder.listSync().whereType<File>()) {
    file.setLastModifiedSync(then);
  }
  final result = Platform.isWindows
      ? await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          "(Get-Item -LiteralPath '${folder.path}').LastWriteTime = "
              "(Get-Date).AddHours(-1)",
        ])
      : await Process.run('touch', [
          '-m',
          '-d',
          // The form both GNU's and BSD's touch read.
          then.toIso8601String().substring(0, 19),
          folder.path,
        ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
}

/// What the privacy section says of a meeting recorded on this computer,
/// on the computer the tests run on: the real app, its real files, and
/// [FakeMeetingAudio] for the sound.
void main() {
  late Directory root;
  late Directory temporary;
  late MemoryLocalStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('meeting-privacy');
    temporary = await Directory.systemTemp.createTemp('meeting-privacy-tmp');
    PathProviderPlatform.instance = _Paths(root, temporary);
    store = MemoryLocalStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    MeetingPrefs(store).start = MeetingStart.record;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _panel,
          (call) async => switch (call.method) {
            'isSupported' => true,
            'show' => 99,
            _ => null,
          },
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_panel, null);
    for (final dir in [root, temporary]) {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  Future<void> until(WidgetTester tester, bool Function() done) async {
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('timed out');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// The app, a two-second call it records, and the note it is kept in.
  Future<(String, Directory)> record(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 760);
    addTearDown(tester.view.reset);
    await notes.load();
    prefs.load();
    final audio = _Audio();
    final calendars = fakeSource(keychain: MemorySecureStore(), store: store);
    addTearDown(calendars.dispose);
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store),
        calendars: calendars,
        meetingAudio: audio,
      ),
    );
    await until(tester, () => audio.watching);
    audio.startCall(_zoom);
    await until(tester, () => audio.capturing);
    audio.play(const Duration(seconds: 2));
    audio.endCall(_zoom);
    await until(tester, () => audio.calledLog.contains('stop'));
    NoteMeetingRef? ref() {
      for (final note in notes.notes) {
        for (final ref in note.attachments.whereType<NoteMeetingRef>()) {
          return ref;
        }
      }
      return null;
    }

    await until(tester, () => ref() != null);
    final id = notes.notes
        .firstWhere((n) => n.attachments.any((a) => a is NoteMeetingRef))
        .id;
    final folder = Directory('${root.path}/meetings/${ref()!.folder}');
    expect(folder.existsSync(), isTrue, reason: 'the recording is on disk');
    // Its folder says once its note is on disk: what the test then does to
    // the folder's times isn't written over.
    await until(
      tester,
      () =>
          (jsonDecode(File('${folder.path}/meeting.json').readAsStringSync())
              as Map<String, dynamic>)['placed'] ==
          true,
    );
    expect(
      folder.listSync().whereType<File>().where((f) => f.path.endsWith('.m4a')),
      isNotEmpty,
    );
    return (id, folder);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Future<void> quit(WidgetTester tester) async {
    await tester.pump(MeetingControlPanel.showTimeout);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.pump(MeetingControlPanel.showTimeout);
    await settle(tester);
  }

  testWidgets('the sound stays while its note is in Recently deleted, and '
      'goes once the note leaves it', (tester) async {
    final (id, folder) = await record(tester);
    notes.trashAll([id]);
    var swept = false;
    unawaited(notes.sweepBlobs().then((_) => swept = true));
    await until(tester, () => swept);
    expect(folder.existsSync(), isTrue, reason: 'Restore brings both back');
    notes.deleteAll([id]);
    // A recording the sweep left alone while it might still be written to.
    await tester.runAsync(() => _settle(folder));
    swept = false;
    unawaited(notes.sweepBlobs().then((_) => swept = true));
    await until(tester, () => swept);
    expect(folder.existsSync(), isFalse);
    await quit(tester);
  });

  testWidgets('removing the account\'s data from this computer takes the '
      'meetings recorded on it, and the list of those still to be written '
      'up', (tester) async {
    await record(tester);
    await settle(tester);
    await quit(tester);
    await tester.runAsync(
      () => AccountRemoval(store: store, secrets: const {}).run(),
    );
    final meetings = Directory('${root.path}/meetings');
    expect(!meetings.existsSync() || meetings.listSync().isEmpty, isTrue);
    expect(File('${root.path}/meeting-notes.json').existsSync(), isFalse);
  });

  testWidgets('a meeting\'s note is found by search and read by Kapy AI: '
      'what is in its meeting counts', (tester) async {
    final (id, _) = await record(tester);
    final note = notes.notes.firstWhere((n) => n.id == id);
    final ref = note.attachments.whereType<NoteMeetingRef>().single;
    expect(note.searchText, isNot(contains('pricing page slips')));
    final heard = ref.copyWith(
      transcript: VoiceTranscript(
        lang: 'en',
        engine: 'test',
        at: 1,
        segments: const [
          TranscriptSegment(s: 0, e: 2000, t: 'The pricing page slips a week'),
        ],
      ),
    );
    notes.updateDocument(id, note.body, note.formats, [
      for (final a in note.attachments) a == ref ? heard : a,
    ]);
    final written = notes.notes.firstWhere((n) => n.id == id);
    expect(written.matches('pricing slips'), isTrue);
    expect(written.readText(const {}), contains('The pricing page slips'));
    await quit(tester);
  });
}
