import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_note_record.dart';

import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'fake_meeting_audio.dart';

/// A recorder that only says what it was asked and moves to the state it
/// would reach.
class _Recorder extends MeetingRecorder {
  _Recorder()
    : super(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );

  final asked = <String>[];

  Recording get _recording => Recording(
    call: null,
    startedAt: clock.now(),
    hearing: MeetingHearing.callAndRoom,
  );

  @override
  Future<void> record({CallApp? call, bool byItself = false}) async {
    asked.add('record');
    value = _recording;
  }

  @override
  Future<void> pause() async {
    asked.add('pause');
    if (value case final Recording state) value = state.offTheRecord;
  }

  @override
  Future<void> resume() async {
    asked.add('resume');
    if (value case final OffTheRecord state) value = state.onTheRecord;
  }

  @override
  Future<void> stop() async {
    asked.add('stop');
    value = const Ended(EndReason.stopped, null);
  }

  @override
  Future<void> stopAndDelete() async {
    asked.add('delete');
    value = const Ended(EndReason.deleted, null);
  }
}

NoteMeeting _meeting({Duration endsIn = const Duration(minutes: 20)}) {
  final now = clock.now();
  return NoteMeeting(
    source: MeetingSource.google,
    calendar: 'work',
    event: 'sync',
    title: 'Weekly design sync',
    start: now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
    end: now.add(endsIn).millisecondsSinceEpoch,
  );
}

void main() {
  setUpAll(loadTestFonts);

  late MeetingPrefs prefs;
  late _Recorder recorder;
  late MeetingControl control;

  setUp(() {
    prefs = MeetingPrefs(MemoryLocalStore());
    recorder = _Recorder();
    control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (_) async {},
    );
  });

  tearDown(() {
    control.dispose();
    recorder.dispose();
  });

  Future<void> pump(
    WidgetTester tester,
    NoteMeeting meeting, {
    bool dark = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: Scaffold(
          body: Center(
            child: MeetingNoteRecord(
              control: control,
              meeting: meeting,
              phone: false,
            ),
          ),
        ),
      ),
    );
  }

  Finder key(String name) => find.byKey(ValueKey(name));

  /// [meeting] recording, as Record in its note starts it.
  Future<void> recordingOf(NoteMeeting meeting) async {
    await control.record(meeting: eventFromCopy(meeting));
    recorder.asked.clear();
  }

  void offTheRecord() {
    if (recorder.value case final Recording state) {
      recorder.value = state.offTheRecord;
    }
  }

  Future<void> end(WidgetTester tester) async {
    recorder.value = const Ended(EndReason.stopped, null);
    await tester.pump(MeetingControl.startedFor);
  }

  testWidgets('a meeting not over yet offers Record, and it records', (
    tester,
  ) async {
    await pump(tester, _meeting());
    expect(find.text('Record'), findsOneWidget);
    expect(find.bySemanticsLabel('Record this meeting'), findsOneWidget);
    await tester.tap(key('note-meeting-record'));
    await tester.pump();
    expect(recorder.asked, ['record']);
    expect(key('note-meeting-record'), findsNothing);
    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    await end(tester);
  });

  testWidgets('off the record and back, then Stop', (tester) async {
    await recordingOf(_meeting());
    await pump(tester, _meeting());
    await tester.pump(const Duration(seconds: 65));
    expect(find.text('1:05'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Recording, 1:05. Off the record'),
      findsOneWidget,
    );
    expect(find.byTooltip('Go off the record'), findsOneWidget);

    await tester.tap(key('note-meeting-off-the-record'));
    await tester.pump();
    expect(recorder.asked, ['pause']);
    expect(find.text('Off the record · 0:00'), findsOneWidget);
    expect(find.byTooltip('Resume'), findsOneWidget);
    final words = tester.widget<Text>(find.text('Off the record · 0:00'));
    expect(words.style?.color, const Color(0xFF8F5D14));

    await tester.tap(key('note-meeting-off-the-record'));
    await tester.pump();
    expect(recorder.asked, ['pause', 'resume']);

    await tester.tap(key('note-meeting-stop'));
    await tester.pump();
    expect(recorder.asked, ['pause', 'resume', 'stop']);
    expect(find.text('Record'), findsOneWidget);
    await tester.pump(MeetingControl.startedFor);
  });

  testWidgets('Stop and delete, with the control\'s words, keeps nothing', (
    tester,
  ) async {
    await recordingOf(_meeting());
    await pump(tester, _meeting());
    expect(find.text('Stop and delete'), findsOneWidget);
    expect(
      find.byTooltip('Deletes what was recorded so far. Your own notes stay'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Stop and delete. Deletes what was recorded so far. Your own notes stay',
      ),
      findsOneWidget,
    );
    await tester.tap(key('note-meeting-stop-and-delete'));
    await tester.pump();
    expect(recorder.asked, ['delete']);
    expect(control.face, isA<ControlDeleted>());
    await tester.pump(MeetingControl.startedFor);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('without a mouse: Tab reaches Off the record, Stop and Stop '
      'and delete, and Enter presses them', (tester) async {
    await recordingOf(_meeting());
    await pump(tester, _meeting());
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    bool focused(String name) => Focus.of(
      tester.element(
        find.descendant(of: key(name), matching: find.byType(Text)).first,
      ),
    ).hasFocus;

    await press(LogicalKeyboardKey.tab);
    expect(focused('note-meeting-off-the-record'), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(recorder.asked, ['pause']);
    await press(LogicalKeyboardKey.space);
    expect(recorder.asked, ['pause', 'resume']);
    await press(LogicalKeyboardKey.tab);
    expect(focused('note-meeting-stop'), isTrue);
    await press(LogicalKeyboardKey.tab);
    expect(focused('note-meeting-stop-and-delete'), isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await press(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    expect(focused('note-meeting-stop'), isTrue);
    await press(LogicalKeyboardKey.enter);
    expect(recorder.asked, ['pause', 'resume', 'stop']);
    await tester.pump(MeetingControl.startedFor);
  });

  testWidgets('off the record reads in a lighter amber when dark', (
    tester,
  ) async {
    await recordingOf(_meeting()).then((_) => offTheRecord());
    await pump(tester, _meeting(), dark: true);
    final words = tester.widget<Text>(find.text('Off the record · 0:00'));
    expect(words.style?.color, const Color(0xFFE0A040));
    await end(tester);
  });

  testWidgets("Record makes the recording the note's meeting's, which its "
      'note then shows', (tester) async {
    await pump(tester, _meeting());
    await tester.tap(key('note-meeting-record'));
    await tester.pump();
    expect(control.meeting?.eventId, 'sync');
    expect(control.meeting?.calendarId, 'work');
    expect(recordsMeeting(control, _meeting()), isTrue);
    expect(key('note-meeting-stop'), findsOneWidget);
    await end(tester);
  });

  testWidgets("a recording that isn't this meeting's shows nothing here: "
      "neither Record nor that recording's Stop", (tester) async {
    recorder.value = Recording(
      call: null,
      startedAt: clock.now(),
      hearing: MeetingHearing.callAndRoom,
    );
    await pump(tester, _meeting());
    expect(find.byType(Text), findsNothing);
    await end(tester);
    expect(find.text('Record'), findsOneWidget, reason: 'as before, after');
  });

  testWidgets('a meeting that is over, or all day, offers nothing', (
    tester,
  ) async {
    await pump(tester, _meeting(endsIn: const Duration(minutes: -1)));
    expect(find.byType(Text), findsNothing);
    final now = clock.now();
    await pump(
      tester,
      NoteMeeting(
        source: MeetingSource.google,
        calendar: 'work',
        event: 'offsite',
        title: 'Offsite',
        start: now.millisecondsSinceEpoch,
        end: now.add(const Duration(days: 1)).millisecondsSinceEpoch,
        allDay: true,
      ),
    );
    expect(find.byType(Text), findsNothing);
  });
}
