import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';
import 'package:kapy_notes/ui/home_page.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../calendar/calendar_fakes.dart';
import 'fake_meeting_audio.dart';

const _panel = MethodChannel('kapynotes/meeting_control');

/// The Mac's meeting audio, as [FakeMeetingAudio] plays it.
class _MacAudio extends FakeMeetingAudio implements PlatformMeetingAudio {
  @override
  Future<bool> microphoneRefused() async => false;

  @override
  Future<Uint8List?> appIcon(String bundleId) async => null;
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
          (call) async => call.method == 'isSupported' ? true : null,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_panel, null);
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<_MacAudio> launch(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 760);
    addTearDown(tester.view.reset);
    await notes.load();
    prefs.load();
    final audio = _MacAudio();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store),
        meetingAudio: audio,
      ),
    );
    return audio;
  }

  /// Real time passes, for the files the recorder reads, with a frame
  /// drawn after each step.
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

  Future<void> quit(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(MeetingControlPanel.showTimeout);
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
}
