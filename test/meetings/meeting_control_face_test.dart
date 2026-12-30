import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:flutter/foundation.dart'
    show FlutterMemoryAllocations, ObjectCreated, ObjectDisposed, ObjectEvent;
import 'package:flutter/rendering.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_language.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_control.dart';

import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'fake_meeting_audio.dart';

const _zoom = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'zoom.us');

CalendarEvent _meeting(String title, List<String> people) => CalendarEvent(
  kind: CalendarKind.google,
  accountId: 'a',
  calendarId: 'c',
  eventId: title,
  title: title,
  start: DateTime(2026, 12, 26, 10),
  end: DateTime(2026, 12, 26, 10, 30),
  attendees: [
    const CalendarPerson(name: 'Sanjay Rao', self: true),
    for (final name in people) CalendarPerson(name: name),
  ],
);

final _quietStart = DateTime(2026, 12, 26, 10);

Recording _recording({bool byItself = false}) => Recording(
  call: _zoom,
  startedAt: clock.now(),
  hearing: MeetingHearing.callAndRoom,
  byItself: byItself,
);

void main() {
  setUpAll(loadTestFonts);

  late MeetingPrefs prefs;
  late MeetingRecorder recorder;
  late MeetingControl control;
  late List<String> copied;
  late List<CalendarEvent> opened;
  late List<String> openedNotes;
  late int edits;
  var settings = 0;
  var languageSettings = 0;
  CalendarEvent? meetingNow;
  MeetingLanguageGap? gap;
  late bool nothing;

  setUp(() {
    prefs = MeetingPrefs(MemoryLocalStore())..offerChatLine = true;
    recorder = MeetingRecorder(
      audio: FakeMeetingAudio(),
      folders: () => throw StateError('never records here'),
    );
    copied = [];
    opened = [];
    openedNotes = [];
    edits = 0;
    settings = 0;
    languageSettings = 0;
    meetingNow = null;
    gap = null;
    nothing = false;
    control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (text) async => copied.add(text),
      meetingNow: () async => meetingNow,
      languageGap: () async => gap,
      writesNothing: () async => nothing,
    );
  });

  tearDown(() {
    control.dispose();
    recorder.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    ControlScreen screen = const ControlScreen(),
    bool aroundNotch = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.grey,
          body: Align(
            alignment: Alignment.topCenter,
            child: ListenableBuilder(
              listenable: control,
              builder: (context, _) => MeetingControlFace(
                face: control.face,
                control: control,
                level: recorder.level,
                screen: screen,
                aroundNotch: aroundNotch,
                onEditLine: () => edits++,
                onOpenNotes: opened.add,
                onMicrophoneSettings: () => settings++,
                onLanguageSettings: () => languageSettings++,
                onOpenNote: openedNotes.add,
                onShareNote: (id) => openedNotes.add('share $id'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Lets the control flow to its new face.
  Future<void> flow(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(MeetingControlFace.flow);
  }

  Future<void> end(WidgetTester tester) async {
    recorder.value = const Ended(EndReason.stopped, null);
    await tester.pump(MeetingControl.copiedFor);
  }

  /// The line under the question's title, whole: never cut off.
  String whole(WidgetTester tester, String containing) {
    final finder = find.textContaining(containing);
    expect(finder, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(finder);
    expect(paragraph.didExceedMaxLines, isFalse);
    return paragraph.text.toPlainText();
  }

  testWidgets('nothing is drawn with nothing to show', (tester) async {
    await pump(tester);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('the question names the meeting and who is in it', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    meetingNow = _meeting('Design review', ['Arjun Mehta', 'Priya']);
    recorder.value = const Asked(_zoom);
    await pump(tester);
    expect(find.text('Design review'), findsOneWidget);
    expect(
      whole(tester, 'written down on'),
      'Arjun and Priya · written down on this Mac',
    );
    expect(find.text('Not now'), findsOneWidget);
    expect(find.text('Record'), findsOneWidget);
  });

  testWidgets('a language this Mac can\'t write down: one sentence on the '
      'question and on the recording, each with Change language, and the '
      'recording goes on', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    gap = (chosen: 'hi', instead: 'en');
    recorder.value = const Asked(_zoom);
    await pump(tester);
    await flow(tester);
    expect(whole(tester, 'can’t write'), 'This Mac can’t write down Hindi');
    // Only recorded here, then: never "written down" above "can't write
    // down" (KAPY-35 rc-log811 add.6).
    expect(whole(tester, 'on this Mac'), 'Recorded on this Mac');
    expect(find.textContaining('written down on'), findsNothing);
    expect(find.text('Record'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-change-language')));
    expect(languageSettings, 1);

    recorder.value = _recording();
    await flow(tester);
    expect(find.byKey(const ValueKey('meeting-unwritten')), findsOneWidget);
    await tester.pump(MeetingControl.startedFor);
    control.toggleOpen();
    await flow(tester);
    expect(find.text('Stop'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-change-language')));
    expect(languageSettings, 2);
    expect(recorder.value, isA<Recording>());
    expect(tester.takeException(), isNull);
    await end(tester);
  });

  testWidgets('a Mac that can write nothing down: the question says the '
      'call is recorded on it, with no language line', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    nothing = true;
    recorder.value = const Asked(_zoom);
    await pump(tester);
    await flow(tester);
    expect(whole(tester, 'on this Mac'), 'Recorded on this Mac');
    expect(find.textContaining('written down on'), findsNothing);
    expect(find.textContaining('can’t write'), findsNothing);
    expect(find.byKey(const ValueKey('meeting-change-language')), findsNothing);
    expect(find.text('Record'), findsOneWidget);
  });

  testWidgets('without a meeting it names the app', (tester) async {
    recorder.value = const Asked(_zoom);
    await pump(tester);
    expect(find.text('A call in zoom.us'), findsOneWidget);
  });

  for (final (platform, device) in [
    (TargetPlatform.linux, 'this computer'),
    (TargetPlatform.windows, 'this PC'),
  ]) {
    group('on \${platform.name}', () {
      setUp(() => AppPlatform.debugTargetPlatformOverride = platform);
      tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

      testWidgets('a long title and five guests keep where it is written', (
        tester,
      ) async {
        meetingNow = _meeting('Quarterly planning ' * 8, [
          'Arjun Mehta',
          'Priya Shah',
          'Li Wei',
          'Sofia Rossi',
          'Kwame Mensah',
        ]);
        recorder.value = const Asked(_zoom);
        await pump(tester);
        expect(tester.takeException(), isNull);
        final line = whole(tester, 'written down on');
        expect(line, endsWith('written down on $device'));
        expect(
          line,
          anyOf(startsWith('Arjun, Priya and 3 more'), startsWith('5 people')),
        );
      });

      testWidgets('names too long for the line give way to a count', (
        tester,
      ) async {
        meetingNow = _meeting('Design review', [
          'Maximiliano-Alessandro Ortega',
          'Bartholomew-Christopher Lee',
          'Wilhelmina-Josephine Park',
          'Kwame Mensah',
        ]);
        recorder.value = const Asked(_zoom);
        await pump(tester);
        expect(
          whole(tester, 'written down on'),
          '4 people · written down on $device',
        );
      });

      testWidgets('with no room even for a count the line wraps', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        meetingNow = _meeting('Design review', [
          for (var i = 0; i < 12; i++) 'Person$i',
        ]);
        recorder.value = const Asked(_zoom);
        await pump(tester);
        expect(tester.takeException(), isNull);
        expect(
          whole(tester, 'written down on'),
          '12 people · written down on $device',
        );
      });
    });
  }

  testWidgets('a call in a browser: More, then Don’t ask in it', (
    tester,
  ) async {
    recorder.value = const Asked(_zoom);
    await pump(tester);
    expect(find.byKey(const ValueKey('meeting-asking-more')), findsNothing);

    const chrome = CallApp(
      pid: 777,
      bundleId: 'com.google.Chrome',
      name: 'Google Chrome',
    );
    recorder.value = const Asked(chrome);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('meeting-asking-more')));
    await tester.pump();
    expect(find.text('Don’t ask in Google Chrome'), findsOneWidget);
    expect(find.text('Turn it back on in Settings › Meetings'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-never-in-browser')));
    await tester.pump();
    expect(recorder.value, isA<NotRecording>());
    expect(prefs.app(chrome.bundleId)?.on, isFalse);
  });

  testWidgets('Not now goes away', (tester) async {
    recorder.value = const Asked(_zoom);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('meeting-not-now')));
    await tester.pump();
    expect(recorder.value, isA<NotRecording>());
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('after a long quiet: Still in the call?, and Keep recording '
      'goes back to recording', (tester) async {
    recorder.value = Recording(
      call: _zoom,
      startedAt: _quietStart,
      hearing: MeetingHearing.callAndRoom,
      stillThere: true,
    );
    await pump(tester);
    expect(find.text('Still in the call?'), findsOneWidget);
    final stops = clockTime((control.face as ControlStillThere).stopsAt);
    expect(
      find.byWidgetPredicate(
        (w) => w is Text && stillThereLines(stops).contains(w.data),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('meeting-quiet-stop')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-keep-recording')));
    await flow(tester);
    expect((recorder.value as Recording).stillThere, isFalse);
    expect(find.text('Still in the call?'), findsNothing);
    await end(tester);
  });

  testWidgets('a meeting in a room is asked about as a meeting', (
    tester,
  ) async {
    recorder.value = Recording(
      call: null,
      startedAt: _quietStart,
      hearing: MeetingHearing.roomOnly,
      stillThere: true,
    );
    await pump(tester);
    expect(find.text('Still in the meeting?'), findsOneWidget);
    expect(find.text('Still in the call?'), findsNothing);
    await end(tester);
  });

  testWidgets('a started recording shows the line to paste', (tester) async {
    recorder.value = _recording();
    await pump(tester);
    expect(find.text('Recording'), findsOneWidget);
    expect(find.text('Line copied'), findsOneWidget);
    expect(find.text(prefs.chatLine), findsOneWidget);
    expect(find.text('Paste it in the call’s chat'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-edit-line')));
    expect(edits, 1);
    await tester.pump(MeetingControl.startedFor);
    await end(tester);
  });

  testWidgets('one that started by itself offers Don’t record', (tester) async {
    meetingNow = _meeting('Standup', []);
    recorder.value = _recording(byItself: true);
    await pump(tester);
    expect(find.text('Recording Standup'), findsOneWidget);
    expect(
      find.text(
        'Started by itself: this meeting is set to record · Line copied',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('meeting-dont-record')), findsOneWidget);
    await tester.pump(MeetingControl.startedFor);
    await end(tester);
  });

  testWidgets('hearing nothing opens the recording to say so; ending so '
      'says why nothing is kept', (tester) async {
    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    await flow(tester);
    expect(find.text('Not hearing anything yet'), findsNothing);
    recorder.value = (recorder.value as Recording).copyWith(nothingHeard: true);
    await flow(tester);
    expect(find.text('Not hearing anything yet'), findsOneWidget);
    recorder.value = const Ended(EndReason.silent, null);
    await flow(tester);
    expect(find.text('Nothing was heard'), findsOneWidget);
    whole(tester, 'were silent the whole time');
    await tester.pump(MeetingControl.nothingHeardShownFor);
  });

  testWidgets('the level bars move a dozen times a second at most, and '
      'not at all while the level holds', (tester) async {
    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    final bars = tester.renderObject<RenderCustomPaint>(
      find.byKey(const ValueKey('meeting-level')),
    );
    var moves = 0;
    bars.painter!.addListener(() => moves++);

    // As loud and as quiet in turn, as often as the recorder says it.
    for (var ms = 0; ms < 2000; ms += 10) {
      if (ms % 120 == 0) recorder.level.value = (ms ~/ 120).isEven ? 0.9 : 0.1;
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(moves, inInclusiveRange(16, 25));

    recorder.level.value = 0.5;
    await tester.pump(const Duration(seconds: 1));
    moves = 0;
    await tester.pump(const Duration(seconds: 2));
    expect(moves, 0);
    await end(tester);
  });

  testWidgets('from one face to the next the shape flows, its size moving '
      'with it', (tester) async {
    Size size() => tester.getSize(find.byType(MeetingControlFace));
    recorder.value = _recording();
    await pump(tester);
    final open = size();
    await tester.pump(MeetingControlFace.flow);
    await tester.pump(MeetingControl.startedFor - MeetingControlFace.flow);
    await tester.pump();
    await tester.pump(MeetingControlFace.flow ~/ 8);
    expect(find.text('Recording'), findsOneWidget, reason: 'fading out');
    await tester.pump(MeetingControlFace.flow * 3 ~/ 8);
    final between = size();
    expect(between.width, lessThan(open.width));
    await tester.pump(MeetingControlFace.flow);
    final small = size();
    expect(small.width, lessThan(between.width));
    expect(small.height, 30);
    expect(find.text('Recording'), findsNothing);
    await end(tester);
  });

  testWidgets('the face coming in is at full strength only once the shape '
      'nearly fits it', (tester) async {
    double strength(String text) => tester
        .widgetList<FadeTransition>(
          find.ancestor(
            of: find.text(text),
            matching: find.byType(FadeTransition),
          ),
        )
        .fold(1.0, (all, fade) => all * fade.opacity.value);
    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    await flow(tester);
    await tester.tap(find.byKey(const ValueKey('meeting-control-small')));
    await tester.pump();
    await tester.pump(MeetingControlFace.flow ~/ 2);
    expect(strength('Stop'), lessThan(0.6));
    await tester.pump(MeetingControlFace.flow ~/ 4);
    expect(strength('Stop'), 1);
    await flow(tester);
    expect(strength('Stop'), 1);
    await end(tester);
  });

  // KAPY-35's N2: N1 in reverse. A face the shape shrinks round fades in
  // 80 ms, before the edge reaches it; one the shape grows from keeps 160.
  testWidgets('the face going is faded before a shrinking shape cuts it, '
      'and fades as before when the shape grows', (tester) async {
    double strength(String text) => tester
        .widgetList<FadeTransition>(
          find.ancestor(
            of: find.text(text),
            matching: find.byType(FadeTransition),
          ),
        )
        .fold(1.0, (all, fade) => all * fade.opacity.value);
    const frame = Duration(milliseconds: 16);
    Future<void> frames(int count) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(frame);
      }
    }

    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    await flow(tester);
    await tester.tap(find.byKey(const ValueKey('meeting-control-small')));
    await flow(tester);
    await tester.tap(find.byKey(const ValueKey('meeting-more')));
    await tester.pump();
    await frames(3);
    expect(
      strength('Off the record'),
      greaterThan(0.6),
      reason: 'the shape grows from the open face: 160 ms',
    );
    await flow(tester);

    control.toggleMenu();
    await tester.pump();
    await frames(3);
    expect(
      strength('Stop and delete'),
      lessThan(0.5),
      reason: 'the shape shrinks round the menu',
    );
    await frames(2);
    expect(find.text('Stop and delete'), findsNothing);
    await flow(tester);
    expect(strength('Stop'), 1);
    await end(tester);
  });

  testWidgets('an hour of recording leaves no animations piling up behind '
      'the face', (tester) async {
    var live = 0;
    void count(ObjectEvent event) {
      if (event.object is! CurvedAnimation) return;
      if (event is ObjectCreated) live++;
      if (event is ObjectDisposed) live--;
    }

    FlutterMemoryAllocations.instance.addListener(count);
    addTearDown(() => FlutterMemoryAllocations.instance.removeListener(count));
    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    await flow(tester);
    await tester.pump(const Duration(seconds: 5));
    final settled = live;
    for (var second = 0; second < 60; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(live, settled, reason: 'a minute of the time ticking');
    await end(tester);
  });

  testWidgets('with Reduce Motion the faces only fade: the shape is the new '
      'one at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getSize(find.byType(MeetingControlFace)).height, 30);
    expect(find.text('Recording'), findsOneWidget, reason: 'fading out');
    await tester.pump(MeetingControlFace.flow);
    expect(find.text('Recording'), findsNothing);
    await end(tester);
  });

  testWidgets('small, it shows the time and opens on a click', (tester) async {
    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    await flow(tester);
    expect(find.text('0:08'), findsOneWidget);
    expect(find.bySemanticsLabel('Recording, 0:08'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-control-small')));
    await flow(tester);
    expect(find.text('Off the record'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    expect(find.text('Your notes'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('meeting-more')));
    await flow(tester);
    expect(find.text('Split here'), findsOneWidget);
    expect(find.text('Copy a line for the chat'), findsOneWidget);
    expect(find.text('Stop and delete'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-copy-line')));
    await tester.pump();
    expect(copied, [prefs.chatLine, prefs.chatLine]);
    expect(find.text('Line copied'), findsOneWidget);
    await tester.pump(MeetingControl.copiedFor);
    expect(find.text('Line copied'), findsNothing);
    await end(tester);
  });

  testWidgets('a screen reader can press every button, not only find it', (
    tester,
  ) async {
    final reader = tester.ensureSemantics();
    SemanticsNode node(String label) =>
        tester.getSemantics(find.bySemanticsLabel(label));
    void canPress(String label) => expect(
      node(label).getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
      reason: label,
    );
    Future<void> press(String label) async {
      canPress(label);
      tester.semantics.tap(find.semantics.byLabel(label));
      await tester.pump();
    }

    recorder.value = const Asked(_zoom);
    await pump(tester);
    canPress('Record');
    await press('Not now');
    expect(recorder.value, isA<NotRecording>());

    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    await press('Recording, 0:08');
    expect(find.text('Stop'), findsOneWidget);
    canPress('Off the record');
    canPress('Stop');
    await press('More');
    await press('Copy a line for the chat');
    expect(copied, hasLength(2));
    await tester.pump(MeetingControl.copiedFor);
    await end(tester);
    reader.dispose();
  });

  testWidgets('around a notch it leaves the notch empty', (tester) async {
    const screen = ControlScreen(notchWidth: 186, notchHeight: 37);
    recorder.value = _recording();
    await pump(tester, screen: screen, aroundNotch: true);
    await tester.pump(MeetingControl.startedFor);
    final small = tester.getSize(
      find.byKey(const ValueKey('meeting-control-small')),
    );
    expect(small, const Size(76 + 186 + 76, 37));

    recorder.value = (recorder.value as Recording).offTheRecord;
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const ValueKey('meeting-control-small'))),
      const Size(124 + 186 + 124, 37),
    );
    expect(find.text('Off the record'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await end(tester);
  });

  testWidgets('off the record, open, it offers Resume and says so', (
    tester,
  ) async {
    meetingNow = _meeting('Standup', []);
    recorder.value = _recording();
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    recorder.value = (recorder.value as Recording).offTheRecord;
    control.toggleOpen();
    await tester.pump();
    expect(find.text('Nothing is recorded'), findsOneWidget);
    expect(find.byKey(const ValueKey('meeting-resume')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-your-notes')));
    expect(opened.single.title, 'Standup');
    await end(tester);
  });

  testWidgets('only the room heard says so', (tester) async {
    recorder.value = Recording(
      call: _zoom,
      startedAt: clock.now(),
      hearing: MeetingHearing.roomOnly,
      roomOnly: RoomOnlyReason.olderSystem,
    );
    await pump(tester);
    await tester.pump(MeetingControl.startedFor);
    control.toggleOpen();
    await tester.pump();
    expect(find.text('Only your microphone is recorded'), findsOneWidget);
    await end(tester);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('a refused microphone says so and leads to Settings on '
        '${platform.name}', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final refusing = _Refusing();
      control.dispose();
      control = MeetingControl(
        recorder: refusing,
        prefs: prefs,
        copy: (text) async => copied.add(text),
        microphoneSettings: microphoneSettingsUrl() != null,
      );
      addTearDown(refusing.dispose);
      refusing.value = const Asked(_zoom);
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('meeting-record')));
      await flow(tester);
      expect(find.text('Couldn’t start recording'), findsOneWidget);
      expect(
        find.textContaining('isn’t allowed to use the microphone. Nothing was'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('meeting-failed-settings')));
      await flow(tester);
      expect(settings, 1);
      expect(find.byType(Text), findsNothing);
    });
  }

  testWidgets('on Linux, with no microphone switch, it only says so', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final refusing = _Refusing();
    control.dispose();
    control = MeetingControl(
      recorder: refusing,
      prefs: prefs,
      copy: (text) async => copied.add(text),
      microphoneSettings: microphoneSettingsUrl() != null,
    );
    addTearDown(refusing.dispose);
    refusing.value = const Asked(_zoom);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('meeting-record')));
    await flow(tester);
    expect(
      find.text(
        'Kapy Notes couldn’t use the microphone. Nothing was recorded.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('meeting-failed-settings')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('meeting-failed-close')));
    await tester.pump();
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('in the snap, it says where the microphone is turned on', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    AppPlatform.debugIsSnapOverride = true;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppPlatform.debugIsSnapOverride = null;
    });
    final refusing = _Refusing();
    control.dispose();
    control = MeetingControl(
      recorder: refusing,
      prefs: prefs,
      copy: (text) async => copied.add(text),
      microphoneSettings: microphoneSettingsUrl() != null,
    );
    addTearDown(refusing.dispose);
    refusing.value = const Asked(_zoom);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('meeting-record')));
    await flow(tester);
    expect(
      find.text(
        'Turn on the microphone for Kapy Notes in Settings, under Apps. '
        'Nothing was recorded.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('meeting-failed-settings')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('meeting-failed-close')));
    await tester.pump();
  });

  test('each computer\'s microphone switch', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    expect(
      '${microphoneSettingsUrl()}',
      'x-apple.systempreferences:com.apple.preference.security'
          '?Privacy_Microphone',
    );
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    expect('${microphoneSettingsUrl()}', 'ms-settings:privacy-microphone');
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    expect(microphoneSettingsUrl(), isNull);
  });

  testWidgets('Deleted says nothing is kept', (tester) async {
    recorder.value = _recording();
    recorder.value = const Ended(EndReason.deleted, null);
    await pump(tester);
    expect(find.text('Deleted'), findsOneWidget);
    expect(
      find.text(
        'Nothing from this call is kept: no sound, no words, no notes.',
      ),
      findsOneWidget,
    );
    await tester.pump(MeetingControl.deletedFor);
    expect(find.byType(Text), findsNothing);
  });

  group('after the call', () {
    const ready = NotesReady(
      noteId: 'n1',
      title: 'Weekly design sync',
      length: Duration(minutes: 42, seconds: 10),
      todos: 3,
      holds: NotesHold.notes,
    );

    testWidgets('Writing is small, says how long, and opens when pressed', (
      tester,
    ) async {
      recorder.value = const Ended(EndReason.callEnded, null);
      control.writing('Weekly design sync', const Duration(seconds: 50));
      await pump(tester);
      expect(find.text('Writing'), findsOneWidget);
      expect(find.text('about 1 min'), findsOneWidget);
      expect(find.text('Weekly design sync'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('meeting-writing-small')));
      await flow(tester);
      expect(find.text('Writing the notes'), findsOneWidget);
      expect(find.text('Weekly design sync · about 1 min'), findsOneWidget);
      control.ready(null);
      await tester.pump();
    });

    testWidgets('Writing with no summary to come says it writes the words', (
      tester,
    ) async {
      recorder.value = const Ended(EndReason.callEnded, null);
      control.writing('Call at 10:15', null, notes: false);
      await pump(tester);
      expect(find.text('Writing'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('meeting-writing-small')));
      await tester.pump();
      expect(find.text('Writing down what was said'), findsOneWidget);
      expect(find.text('Writing the notes'), findsNothing);
      control.ready(null);
      await tester.pump();
    });

    test('how long is said in whole minutes, never under one', () {
      expect(writingLeft(const Duration(seconds: 20)), 'about 1 min');
      expect(writingLeft(const Duration(seconds: 61)), 'about 2 min');
    });

    testWidgets('Writing with no estimate says only that', (tester) async {
      recorder.value = const Ended(EndReason.callEnded, null);
      control.writing('Call at 10:15', null);
      await pump(tester);
      expect(find.text('Writing'), findsOneWidget);
      expect(find.textContaining('min'), findsNothing);
      control.ready(null);
      await tester.pump();
    });

    testWidgets('around a notch Writing leaves the notch empty', (
      tester,
    ) async {
      const screen = ControlScreen(notchWidth: 186, notchHeight: 37);
      recorder.value = const Ended(EndReason.callEnded, null);
      control.writing('Weekly design sync', const Duration(minutes: 3));
      await pump(tester, screen: screen, aroundNotch: true);
      final lead = tester.getRect(find.text('Writing'));
      final trail = tester.getRect(find.text('about 3 min'));
      expect(trail.left - lead.right, greaterThan(186));
      expect(tester.getSize(find.byType(MeetingControlFace)).height, 37);
      control.ready(null);
      await tester.pump();
    });

    testWidgets('Notes are ready names the meeting, and Open opens it', (
      tester,
    ) async {
      recorder.value = const Ended(EndReason.callEnded, null);
      control.ready(ready);
      await pump(tester);
      expect(find.text('Notes are ready'), findsOneWidget);
      expect(
        find.text('Weekly design sync · 42 min · 3 to-dos'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('meeting-ready-open')));
      await tester.pump();
      expect(openedNotes, ['n1']);
      expect(control.face, isA<ControlHidden>());
    });

    testWidgets('Share beside Open opens the note with its Share', (
      tester,
    ) async {
      recorder.value = const Ended(EndReason.callEnded, null);
      control.ready(ready);
      await pump(tester);
      final share = find.byKey(const ValueKey('meeting-ready-share'));
      final open = find.byKey(const ValueKey('meeting-ready-open'));
      expect(tester.getRect(share).right, lessThan(tester.getRect(open).left));
      await tester.tap(share);
      await tester.pump();
      expect(openedNotes, ['share n1']);
      expect(control.face, isA<ControlHidden>());
    });

    testWidgets('its close puts it away and opens nothing', (tester) async {
      recorder.value = const Ended(EndReason.callEnded, null);
      control.ready(ready);
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('meeting-ready-close')));
      await tester.pump();
      expect(openedNotes, isEmpty);
      expect(control.face, isA<ControlHidden>());
    });

    test('what it says stays true for what the note holds', () {
      NotesReady holding(NotesHold holds, {int todos = 0}) => NotesReady(
        noteId: 'n',
        title: 'Standup',
        length: const Duration(seconds: 20),
        todos: todos,
        holds: holds,
      );
      expect(readyWords(holding(NotesHold.notes, todos: 1)), (
        title: 'Notes are ready',
        sub: 'Standup · 20 sec · 1 to-do',
      ));
      expect(readyWords(holding(NotesHold.notes)), (
        title: 'Notes are ready',
        sub: 'Standup · 20 sec',
      ));
      expect(readyWords(holding(NotesHold.words, todos: 2)), (
        title: 'What was said is written down',
        sub: 'Standup · 20 sec',
      ));
      expect(readyWords(holding(NotesHold.recording)), (
        title: 'The recording is kept in a note',
        sub: 'Standup · 20 sec',
      ));
    });

    testWidgets('a screen reader hears both, and can press Open and Close', (
      tester,
    ) async {
      final reader = tester.ensureSemantics();
      recorder.value = const Ended(EndReason.callEnded, null);
      control.writing('Weekly design sync', const Duration(seconds: 90));
      await pump(tester);
      final writing = tester
          .getSemantics(find.bySemanticsLabel('Writing the notes, about 2 min'))
          .getSemanticsData();
      expect(writing.flagsCollection.isLiveRegion, isTrue);
      expect(writing.hasAction(SemanticsAction.tap), isTrue);

      control.ready(ready);
      await flow(tester);
      final words = tester
          .getSemantics(find.text('Notes are ready'))
          .getSemanticsData();
      expect(words.flagsCollection.isLiveRegion, isTrue);
      tester.semantics.tap(find.semantics.byLabel('Open'));
      await tester.pump();
      expect(openedNotes, ['n1']);

      control.ready(ready);
      await flow(tester);
      tester.semantics.tap(find.semantics.byLabel('Close'));
      await tester.pump();
      expect(control.face, isA<ControlHidden>());
      reader.dispose();
    });
  });

  test('times read the way clocks do', () {
    expect(controlTime(const Duration(seconds: 5)), '0:05');
    expect(controlTime(const Duration(minutes: 12, seconds: 30)), '12:30');
    expect(
      controlTime(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '1:02:03',
    );
  });

  test('people are named by first name, the person left out, then counted', () {
    expect(meetingPeople(null), isEmpty);
    expect(meetingPeople(_meeting('x', [])), isEmpty);
    expect(meetingPeople(_meeting('x', ['Arjun Mehta'])), ['Arjun']);
    expect(meetingPeople(_meeting('x', ['Arjun', '  '])), [
      'Arjun and 1 more',
      '2 people',
    ]);
    expect(meetingPeople(_meeting('x', ['Arjun', 'Priya'])), [
      'Arjun and Priya',
      '2 people',
    ]);
    expect(meetingPeople(_meeting('x', ['Arjun', 'Priya', 'Li'])), [
      'Arjun, Priya and Li',
      '3 people',
    ]);
    expect(meetingPeople(_meeting('x', ['A', 'B', 'C', 'D', 'E'])), [
      'A, B and 3 more',
      '5 people',
    ]);
    expect(meetingPeople(_meeting('x', ['  ', '  '])), ['2 people']);
  });

  group('a guest the title names isn’t named again under it', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    test('the others still are, and the count leaves the named one out', () {
      expect(askingLines(_meeting('Call with Arjun', ['Arjun Mehta'])), [
        'Written down on this Mac',
      ]);
      expect(
        askingLines(_meeting('Call with Arjun', ['Arjun Mehta', 'Nadia'])),
        ['Nadia · written down on this Mac'],
      );
      expect(
        askingLines(
          _meeting('call with ARJUN', ['Arjun Mehta', 'Nadia', 'Li']),
        ),
        [
          'Nadia and Li · written down on this Mac',
          '2 people · written down on this Mac',
        ],
      );
    });

    test('only as a word of its own: Ana isn’t in Analytics review', () {
      expect(askingLines(_meeting('Analytics review', ['Ana Lima'])), [
        'Ana · written down on this Mac',
      ]);
      expect(askingLines(_meeting('Ana’s review', ['Ana Lima'])), [
        'Written down on this Mac',
      ]);
      expect(askingLines(_meeting('Luc and Jean sync', ['Jean-Luc Picard'])), [
        'Jean-Luc · written down on this Mac',
      ]);
      expect(askingLines(_meeting('Sync with Jean-Luc', ['Jean-Luc Picard'])), [
        'Written down on this Mac',
      ]);
    });

    test('a title with accents', () {
      expect(askingLines(_meeting('Café avec José', ['José García', 'Zoë'])), [
        'Zoë · written down on this Mac',
      ]);
      expect(askingLines(_meeting('Café avec Jose', ['José García'])), [
        'José · written down on this Mac',
      ]);
    });

    test('a title that names everybody leaves just where it is written, '
        'with a capital', () {
      expect(
        askingLines(
          _meeting('Arjun, Priya and Li: 1:1s', ['Arjun', 'Priya', 'Li Wei']),
        ),
        ['Written down on this Mac'],
      );
      expect(
        askingLines(
          _meeting('Arjun / Priya', ['Arjun', 'Priya']),
          unwritten: true,
        ),
        ['Recorded on this Mac'],
      );
      expect(askingLines(null), ['Written down on this Mac']);
    });
  });
}

class _Refusing extends MeetingRecorder {
  _Refusing()
    : super(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );

  @override
  Future<void> record({CallApp? call, bool byItself = false}) async {
    value = const NotRecording();
    throw const MeetingAudioException(MeetingAudioError.microphoneRefused);
  }
}
