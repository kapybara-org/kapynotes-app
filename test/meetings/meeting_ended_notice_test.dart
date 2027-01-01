import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_control.dart';
import 'package:kapy_notes/ui/meeting_note_record.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';
import 'fake_meeting_audio.dart';

void main() {
  late MeetingPrefs prefs;
  late MeetingRecorder recorder;
  late MeetingControl control;
  var foundShortcut = false;

  setUp(() {
    foundShortcut = false;
    prefs = MeetingPrefs(MemoryLocalStore());
    recorder = MeetingRecorder(
      audio: FakeMeetingAudio(),
      folders: () => throw StateError('never records here'),
    );
    control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (_) async {},
    );
  });

  Future<void> pump(
    WidgetTester tester, {
    bool ownInFront = true,
    bool autofocus = false,
  }) async {
    addTearDown(() {
      control.dispose();
      recorder.dispose();
      AppPlatform.debugTargetPlatformOverride = null;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.keyK, control: true):
                  ActivateIntent(),
            },
            child: Actions(
              actions: {
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    foundShortcut = true;
                    return null;
                  },
                ),
              },
              child: Focus(
                autofocus: autofocus,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Notes', key: ValueKey('tab-name')),
                    MeetingPageRow(
                      control: control,
                      ownInFront: () => ownInFront,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a silent end stands below the tab and takes no shortcut', (
    tester,
  ) async {
    await pump(tester, autofocus: true);
    recorder.value = const Ended(EndReason.silent, null);
    await tester.pump();

    final notice = find.byKey(const ValueKey('page-meeting-notice'));
    expect(notice, findsOneWidget);
    expect(find.text('Nothing was heard'), findsOneWidget);
    expect(
      find.text(deletedWords(control.face as ControlDeleted).sub),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(notice).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const ValueKey('tab-name'))).dy,
      ),
      reason: 'below the tab, not over its name',
    );
    expect(find.byType(TextButton), findsNothing);
    expect(
      find.ancestor(of: notice, matching: find.byType(ExcludeFocus)),
      findsOneWidget,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(foundShortcut, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a deleted recording uses the same words as the overlay', (
    tester,
  ) async {
    await pump(tester);
    recorder.value = const Ended(EndReason.deleted, null);
    await tester.pump();
    final words = deletedWords(control.face as ControlDeleted);
    expect(words.title, 'Deleted');
    expect(find.text(words.title), findsOneWidget);
    expect(find.text(words.sub), findsOneWidget);
    expect(find.text('Nothing was heard'), findsNothing);
  });

  testWidgets('the meeting’s own note in front still hides a live recording', (
    tester,
  ) async {
    await pump(tester);
    recorder.value = Recording(
      call: null,
      startedAt: DateTime.now(),
      hearing: MeetingHearing.callAndRoom,
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('page-meeting-row')), findsNothing);
  });

  testWidgets(
    'a Mac menu-bar control does not also put the notice on the page',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      await pump(tester);
      recorder.value = const Ended(EndReason.silent, null);
      await tester.pump();
      expect(find.byKey(const ValueKey('page-meeting-notice')), findsNothing);
    },
  );

  testWidgets('a Mac that uses notifications still shows the notice', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    prefs.controlIsNotification = true;
    await pump(tester);
    recorder.value = const Ended(EndReason.silent, null);
    await tester.pump();
    expect(find.text('Nothing was heard'), findsOneWidget);
  });
}
