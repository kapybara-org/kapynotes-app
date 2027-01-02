import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_call_strip.dart';
import 'package:kapy_notes/ui/meeting_note_record.dart';

import '../ai/talk/talk_fakes.dart';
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

class _Host implements TalkHost {
  @override
  String? get lang => 'en';

  @override
  Map<String, Object?> context(String heard) => const {'notes': []};

  @override
  Future<String?> answered(String question, TalkDone done) async => null;

  @override
  Future<void> heardOnly(String answerId, String heard) async {}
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

  for (final width in [320.0, 360.0, 375.0, 393.0, 412.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final (off, calling) in [
        (false, false),
        (true, false),
        (false, true),
        (true, true),
      ]) {
        testWidgets('on a phone $width wide, at ${scale * 100}% text, '
            '${off ? 'off' : 'on'} the record: the three stay whole, in '
            'the note and pressable'
            '${calling ? ', with the call in its strip above' : ''}', (
          tester,
        ) async {
          tester.view
            ..physicalSize = Size(width, 800)
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await recordingOf(_meeting());
          if (off) offTheRecord();
          KapyTalk? talk;
          if (calling) {
            AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
            addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
            talk = KapyTalk(
              connect: () async => FakeConnection(),
              audio: FakeAudio(),
              host: _Host(),
            );
            await talk.start();
            talk.giveWay(true);
          }
          await tester.pumpWidget(
            MaterialApp(
              theme: KapyTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (talk != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: KapyCallStrip(
                          talk: talk,
                          onShow: () {},
                          onEnd: () {},
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: MeetingNoteRecord(
                          control: control,
                          meeting: _meeting(),
                          phone: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          for (final (name, edge) in [
            ('note-meeting-off-the-record', 20),
            ('note-meeting-stop', 20),
            ('note-meeting-stop-and-delete', 20),
            if (calling) ...[
              ('kapy-call-show', 16),
              ('kapy-call-mute', 16),
              ('kapy-call-end', 16),
            ],
          ]) {
            final chip = tester.getRect(key(name));
            expect(chip.left, greaterThanOrEqualTo(edge), reason: name);
            expect(chip.right, lessThanOrEqualTo(width - edge), reason: name);
            if (name.startsWith('kapy-call-')) {
              expect(chip.shortestSide, greaterThanOrEqualTo(44));
              expect(key(name).hitTestable(), findsOneWidget, reason: name);
              expect(
                chip.bottom,
                lessThanOrEqualTo(
                  tester.getTopLeft(key('note-meeting-stop')).dy,
                ),
              );
              continue;
            }
            final words = find.descendant(
              of: key(name),
              matching: find.byType(Text),
            );
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: words, matching: find.byType(RichText)),
            );
            expect(
              paragraph.size.height,
              greaterThanOrEqualTo(16 * scale - 0.01),
              reason: '$name reads whole',
            );
            final text = tester.getRect(words);
            expect(chip.contains(text.topLeft), isTrue, reason: name);
            expect(
              chip.contains(text.bottomRight - const Offset(0.01, 0.01)),
              isTrue,
              reason: name,
            );
            expect(key(name).hitTestable(), findsOneWidget, reason: name);
          }
          await tester.tap(key('note-meeting-off-the-record'));
          await tester.tap(key('note-meeting-stop-and-delete'));
          expect(recorder.asked, [off ? 'resume' : 'pause', 'delete']);
          await tester.pump(MeetingControl.startedFor);
          await talk?.end();
          if (calling) await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 10));
        });
      }
    }
  }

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
