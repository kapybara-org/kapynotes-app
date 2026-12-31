import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';
import 'package:kapy_notes/meetings/meeting_player.dart';
import 'package:kapy_notes/meetings/meeting_timeline.dart';
import 'package:kapy_notes/ui/meetings/meeting_block.dart';
import 'package:kapy_notes/ui/meetings/meeting_transcript.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';
import '../support/frames.dart';

const _device = 'Sanjay’s MacBook Air';

/// Thirty days after the meeting, when its computer deletes its sound.
final _until = DateTime(
  2027,
  1,
  8,
  10,
  15,
).add(const Duration(days: 30)).millisecondsSinceEpoch;

NoteMeetingRef _ref({
  MeetingNoteStage stage = MeetingNoteStage.done,
  MeetingOutline? outline,
  bool words = true,
  String device = _device,
  bool stoppedQuiet = false,
  String? language,
  int? soundUntil,
  int durationMs = 42 * 60000 + 10000,
}) => NoteMeetingRef(
  stoppedQuiet: stoppedQuiet,
  language: language,
  soundUntil: soundUntil,
  offset: 0,
  hash: 'meeting-20270108T101500-a9ee088e',
  key: Uint8List(32),
  startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
  durationMs: durationMs,
  stage: stage,
  gaps: const [(20343, 8483)],
  device: device,
  transcript: words
      ? VoiceTranscript(
          lang: 'en',
          engine: 'e',
          at: 1,
          segments: const [
            TranscriptSegment(
              s: 4500,
              e: 7000,
              t: 'Morning, can you hear me alright?',
              speaker: 1,
            ),
            TranscriptSegment(
              s: 8850,
              e: 12000,
              t: 'Yes, loud and clear.',
              speaker: 0,
            ),
            TranscriptSegment(
              s: 30110,
              e: 33000,
              t: 'Agreed. I’ll confirm with them on Monday.',
              speaker: 1,
            ),
          ],
        )
      : null,
  outline: outline,
);

final _outline = MeetingOutline(
  engine: 'cloud',
  at: 1,
  summary:
      'Launch moves a week, to Fri 22 Jan, so the store pictures can show '
      'the new sidebar. The price stays as it is. Priya confirms the new date '
      'with the store on Monday; Arjun redoes the pictures by Thursday.',
  decisions: const [
    MeetingMoment(16 * 60000, 'Launch on Fri 22 Jan, not the 15th'),
    MeetingMoment(29 * 60000, 'Keep today’s price'),
  ],
  todos: const [
    MeetingTodo(
      'Confirm the launch date with the store',
      who: 'Priya',
      due: '2027-01-11',
    ),
    MeetingTodo('Redo the store pictures', who: 'Arjun', due: '2027-01-14'),
    MeetingTodo('Send Priya the new screenshots', who: 'You', task: 't1'),
  ],
  timeline: const [
    MeetingMoment(0, 'Where the launch stands'),
    MeetingMoment(9 * 60000, 'The store pictures still show the old sidebar'),
  ],
);

class _Opened {
  final transcripts = <(String, int?)>[];
  final todos = <List<int>>[];
  var setUp = 0;
  var chose = 0;
  final again = <String>[];
  final languages = <String?>[];
}

class _Backend implements VoicePlayerBackend {
  final positionController = StreamController<Duration>.broadcast();
  final completionController = StreamController<void>.broadcast();
  final aloudController = StreamController<bool>.broadcast();
  final seeks = <Duration>[];
  int plays = 0;
  int disposals = 0;

  @override
  Future<Duration?> load(File file) async => const Duration(seconds: 50);
  @override
  Future<void> play() async => plays++;
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async => seeks.add(position);
  @override
  Future<void> setSpeed(double value) async {}
  @override
  Future<void> stop() async {}
  @override
  Stream<Duration> get positions => positionController.stream;
  @override
  Stream<void> get completions => completionController.stream;
  @override
  Stream<bool> get aloud => aloudController.stream;
  @override
  Future<void> dispose() async => disposals++;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => RegionTime.current.value = const RegionTime(use24Hour: false));
  tearDown(() => RegionTime.current.value = const RegionTime());

  Future<_Opened> pump(
    WidgetTester tester,
    Widget child, {
    String thisDevice = _device,
    bool soundHere = true,
  }) async {
    final opened = _Opened();
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: MeetingNoteScope(
            openTranscript: (noteId, ref, {atMs}) =>
                opened.transcripts.add((noteId, atMs)),
            addTodos: (noteId, ref, indices) async => opened.todos.add(indices),
            thisDevice: () => thisDevice,
            setUpSpeech: () => opened.setUp++,
            chooseLanguage: () => opened.chose++,
            languageGap: () async => (chosen: 'hi', instead: 'en'),
            writeAgain: (noteId, ref, {language}) async {
              opened.again.add(noteId);
              opened.languages.add(language);
              return soundHere;
            },
            hasSound: (ref) async => soundHere,
            child: Align(alignment: Alignment.topLeft, child: child),
          ),
        ),
      ),
    );
    return opened;
  }

  Widget block(NoteMeetingRef ref, {double width = 560}) => SizedBox(
    width: width,
    child: MeetingBlock(ref: ref, noteId: 'n', width: width),
  );

  group('the block in the note', () {
    testWidgets('takes the room it draws, in every state', (tester) async {
      for (final ref in [
        _ref(outline: _outline),
        _ref(),
        _ref(stage: MeetingNoteStage.words, words: false),
        _ref(stage: MeetingNoteStage.outline),
        _ref(stage: MeetingNoteStage.needsSpeech, words: false),
        _ref(stage: MeetingNoteStage.needsSpeech, words: false, language: 'hi'),
        _ref(
          stage: MeetingNoteStage.needsSpeech,
          words: false,
          language: 'hi',
          soundUntil: _until,
        ),
        _ref(
          stage: MeetingNoteStage.needsSpeech,
          words: false,
          soundUntil: _until,
        ),
        _ref(
          stage: MeetingNoteStage.soundGone,
          words: false,
          soundUntil: _until,
        ),
        _ref(stage: MeetingNoteStage.nothingSaid, words: false),
        _ref(stage: MeetingNoteStage.unwritten, words: false),
        _ref(outline: _outline, stoppedQuiet: true),
        _ref(stage: MeetingNoteStage.words, words: false, stoppedQuiet: true),
      ]) {
        for (final width in [320.0, 560.0]) {
          await pump(tester, block(ref, width: width));
          await tester.pump();
          final palette = tester.element(find.byType(MeetingBlock)).palette;
          expect(
            tester.getSize(find.byType(MeetingBlock)).height,
            MeetingBlock.heightOf(ref, width, palette),
            reason: '${ref.stage} at $width',
          );
        }
      }
    });

    testWidgets('a written-up meeting: summary, decisions, to-dos, timeline', (
      tester,
    ) async {
      final opened = await withClock(
        Clock.fixed(DateTime(2027, 1, 8, 11)),
        () => pump(tester, block(_ref(outline: _outline))),
      );
      for (final heading in ['Summary', 'Decisions', 'To-dos', 'Timeline']) {
        expect(find.text(heading), findsOneWidget);
      }
      expect(find.text('Launch on Fri 22 Jan, not the 15th'), findsOneWidget);
      expect(find.text('10:31 AM'), findsOneWidget);
      expect(find.text('Priya · Mon 11 Jan'), findsOneWidget);
      expect(find.text('Not recorded · 8 sec'), findsOneWidget);

      await tester.tap(find.text('Add 2 to Tasks'));
      expect(opened.todos, [
        [0, 1],
      ]);

      await tester.tap(find.text('Keep today’s price'));
      await tester.tap(find.text('Where the launch stands'));
      expect(opened.transcripts, [('n', 29 * 60000), ('n', 0)]);
    });

    testWidgets('one that stopped by itself says when', (tester) async {
      await pump(tester, block(_ref(outline: _outline, stoppedQuiet: true)));
      expect(
        find.text(meetingStoppedQuiet('10:57 AM')),
        findsOneWidget,
        reason: '42 min 10 s after 10:15',
      );
      await pump(tester, block(_ref(outline: _outline)));
      expect(find.byKey(const ValueKey('meeting-stopped-quiet')), findsNothing);
    });

    testWidgets('every time follows the one clock and the notes’ time zone', (
      tester,
    ) async {
      RegionTime.current.value = const RegionTime(use24Hour: true);
      await pump(tester, block(_ref(outline: _outline)));
      expect(find.text('10:31'), findsOneWidget);
      expect(find.text('10:31 AM'), findsNothing);

      // Notes dated an hour and a half east of this device.
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: MeetingNoteScope(
              openTranscript: (_, _, {atMs}) {},
              addTodos: (_, _, _) async {},
              thisDevice: () => _device,
              displayTime: (at) =>
                  at.toLocal().add(const Duration(minutes: 90)),
              child: block(_ref(outline: _outline)),
            ),
          ),
        ),
      );
      expect(find.text('12:01'), findsOneWidget);
    });

    testWidgets('one to-do at a time, from its row', (tester) async {
      final opened = await pump(tester, block(_ref(outline: _outline)));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      await gesture.moveTo(
        tester.getCenter(find.text('Redo the store pictures')),
      );
      await tester.pump();
      await tester.tap(find.text('Add to Tasks'));
      expect(opened.todos, [
        [1],
      ]);
      await gesture.removePointer();
    });

    testWidgets('without Kapy AI: the words make the timeline', (tester) async {
      await pump(tester, block(_ref()));
      expect(find.text('Summary'), findsNothing);
      expect(find.text('Timeline'), findsOneWidget);
      expect(find.text('Morning, can you hear me alright?'), findsOneWidget);
      expect(
        find.text('Agreed. I’ll confirm with them on Monday.'),
        findsOneWidget,
      );
      expect(find.text('Not recorded · 8 sec'), findsOneWidget);
    });

    testWidgets('says how far it is, and where', (tester) async {
      await pump(
        tester,
        block(_ref(stage: MeetingNoteStage.words, words: false)),
      );
      expect(find.text('Writing down what was said…'), findsOneWidget);
      expect(
        find.text('Timeline'),
        findsNothing,
        reason: 'not a timeline of only what wasn’t recorded',
      );

      await pump(
        tester,
        block(_ref(stage: MeetingNoteStage.words, words: false)),
        thisDevice: 'Sanjay’s iPhone',
      );
      expect(
        find.text('Writing down what was said on Sanjay’s MacBook Air…'),
        findsOneWidget,
      );

      await pump(tester, block(_ref(stage: MeetingNoteStage.outline)));
      expect(find.text('Writing the summary…'), findsOneWidget);
      expect(find.text('Timeline'), findsOneWidget);

      await pump(
        tester,
        block(_ref(stage: MeetingNoteStage.nothingSaid, words: false)),
      );
      expect(find.text('Nothing anyone said was heard'), findsOneWidget);

      await pump(
        tester,
        block(_ref(stage: MeetingNoteStage.unwritten, words: false)),
      );
      expect(
        find.text('What was said couldn’t be written down'),
        findsOneWidget,
      );
    });

    testWidgets('a summary that couldn’t be written keeps the words and '
        'offers Try again, with or without the sound', (tester) async {
      final ref = _ref(
        stage: MeetingNoteStage.done,
      ).copyWith(outline: null, outlineMissed: true);
      final opened = await pump(tester, block(ref), soundHere: false);
      await tester.pump();
      expect(find.text('The summary couldn’t be written'), findsOneWidget);
      expect(find.text('Timeline'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('meeting-try-again')));
      expect(opened.again, ['n']);

      await pump(tester, block(ref.copyWith(outlineMissed: false)));
      await tester.pump();
      expect(find.text('The summary couldn’t be written'), findsNothing);
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('couldn’t be written down offers Try again while its sound '
        'is here', (tester) async {
      final ref = _ref(stage: MeetingNoteStage.unwritten, words: false);
      final opened = await pump(tester, block(ref));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('meeting-try-again')));
      expect(opened.again, ['n']);

      await pump(tester, block(ref), soundHere: false);
      await tester.pump();
      expect(find.text('Try again'), findsNothing);

      await pump(tester, block(ref), thisDevice: 'Sanjay’s iPhone');
      await tester.pump();
      expect(find.text('Try again'), findsNothing);

      await pump(tester, block(_ref(stage: MeetingNoteStage.words)));
      await tester.pump();
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('while it’s written, the pie turns a few times a second, '
        'not every frame', (tester) async {
      await pump(tester, block(_ref(stage: MeetingNoteStage.words)));
      expect(
        await framesAskedForInASecond(tester),
        lessThanOrEqualTo(6),
        reason: 'a frame a step, not one at every 120 Hz refresh',
      );
    });

    testWidgets('waiting to write words down offers Set up here only', (
      tester,
    ) async {
      final ref = _ref(stage: MeetingNoteStage.needsSpeech, words: false);
      final opened = await pump(tester, block(ref));
      await tester.tap(find.text('Set up'));
      expect(opened.setUp, 1);

      await pump(tester, block(ref), thisDevice: 'Sanjay’s iPhone');
      expect(find.text('Set up'), findsNothing);
      expect(
        find.text(
          'What was said gets written down once Sanjay’s MacBook Air is set up for it',
        ),
        findsOneWidget,
      );
    });

    // KAP-1009: a meeting in a language its computer can't write down said
    // only that the computer wasn't set up, and never got its words.
    testWidgets('waiting for a language this computer has: names it, and '
        'offers another language or this computer\'s own', (tester) async {
      final ref = _ref(
        stage: MeetingNoteStage.needsSpeech,
        words: false,
        language: 'hi',
      );
      final opened = await pump(tester, block(ref));
      await tester.pump();
      expect(find.text('This computer can’t write down Hindi'), findsOneWidget);
      expect(find.text('Set up'), findsNothing);
      await tester.tap(find.text('Change language'));
      expect(opened.chose, 1);
      await tester.tap(find.text('Write it down in English'));
      expect(opened.languages, ['en']);

      await pump(tester, block(ref), thisDevice: 'Sanjay’s iPhone');
      await tester.pump();
      expect(
        find.text('Sanjay’s MacBook Air can’t write down Hindi'),
        findsOneWidget,
      );
      expect(find.text('Change language'), findsNothing);
      expect(
        find.text('The sound is kept on Sanjay’s MacBook Air'),
        findsOneWidget,
      );
    });

    // KAP-1009: a recording waits to be written down for as long as it
    // takes, but its sound goes as Settings › Meetings says.
    testWidgets('while it waits, says until when the sound is kept, here '
        'and elsewhere', (tester) async {
      await withClock(Clock.fixed(DateTime(2027, 1, 8, 11)), () async {
        final model = _ref(
          stage: MeetingNoteStage.needsSpeech,
          words: false,
          soundUntil: _until,
        );
        await pump(tester, block(model));
        expect(find.text('Set up'), findsOneWidget);
        expect(
          find.text('The sound is kept until Sun\u00A07\u00A0Feb'),
          findsOneWidget,
        );

        final language = _ref(
          stage: MeetingNoteStage.needsSpeech,
          words: false,
          language: 'hi',
          soundUntil: _until,
        );
        await pump(tester, block(language));
        await tester.pump();
        expect(find.text('Change language'), findsOneWidget);
        expect(find.text('Write it down in English'), findsOneWidget);
        expect(
          find.text('Sound kept until Sun\u00A07\u00A0Feb'),
          findsOneWidget,
        );

        await pump(tester, block(language), thisDevice: 'Sanjay’s iPhone');
        await tester.pump();
        expect(find.text('Change language'), findsNothing);
        expect(
          find.text(
            'The sound is kept on Sanjay’s MacBook Air until Sun\u00A07\u00A0Feb',
          ),
          findsOneWidget,
        );
      });
    });

    testWidgets('its sound deleted before it was written down: says so, '
        'and offers nothing that needs it', (tester) async {
      final ref = _ref(
        stage: MeetingNoteStage.soundGone,
        words: false,
        soundUntil: _until,
      );
      for (final device in [_device, 'Sanjay’s iPhone']) {
        await pump(tester, block(ref), thisDevice: device);
        await tester.pump();
        expect(
          find.text(
            'The sound was deleted after 30 days, before it could be written down',
          ),
          findsOneWidget,
        );
        for (final offer in [
          'Change language',
          'Write it down in English',
          'Try again',
          'Set up',
        ]) {
          expect(find.text(offer), findsNothing, reason: offer);
        }
        expect(find.byKey(const ValueKey('meeting-sound-kept')), findsNothing);
      }
      expect(
        meetingSoundGone(
          _ref(
            stage: MeetingNoteStage.soundGone,
            soundUntil: DateTime(
              2027,
              1,
              8,
              10,
              15,
            ).add(const Duration(days: 7)).millisecondsSinceEpoch,
          ),
        ),
        'The sound was deleted after 7 days, before it could be written down',
      );
    });

    testWidgets('Recording · 42 min opens what was said', (tester) async {
      final opened = await pump(
        tester,
        MeetingRecordedChip(ref: _ref(), noteId: 'n', phone: false),
      );
      expect(find.text('Recording · 42 min'), findsOneWidget);
      await tester.tap(find.text('Recording · 42 min'));
      expect(opened.transcripts, [('n', null)]);
    });

    testWidgets('says how long the sound is, without the time off the '
        'record (KAP-1092)', (tester) async {
      final half = NoteMeetingRef(
        offset: 0,
        hash: 'meeting-20270108T101500-a9ee088e',
        key: Uint8List(32),
        startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
        durationMs: 30 * 60000,
        stage: MeetingNoteStage.done,
        gaps: const [(5 * 60000, 20 * 60000)],
        device: _device,
      );
      expect(meetingSoundMs(half), 10 * 60000);
      await pump(
        tester,
        MeetingRecordedChip(ref: half, noteId: 'n', phone: false),
      );
      expect(find.text('Recording · 10 min'), findsOneWidget);
    });

    testWidgets('a recording under a minute says its seconds', (tester) async {
      final short = NoteMeetingRef(
        offset: 0,
        hash: 'meeting-20270108T101500-a9ee088e',
        key: Uint8List(32),
        startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
        durationMs: 15000,
        stage: MeetingNoteStage.done,
        device: _device,
      );
      await pump(
        tester,
        MeetingRecordedChip(ref: short, noteId: 'n', phone: false),
      );
      expect(find.text('Recording · 15 sec'), findsOneWidget);
    });

    test('a time after the start reads as a time into the sound, and back; '
        'the export\'s stamps are the sound\'s (KAP-1092)', () {
      final ref = _ref(durationMs: 58730, outline: _outline);
      expect(meetingSoundAt(ref, 4500), 4500);
      expect(meetingSoundAt(ref, 20343), 20343);
      // Nothing was recorded from 20.3 s for 8.5 s: there, the sound goes on.
      expect(meetingSoundAt(ref, 25000), 20343);
      expect(meetingSoundAt(ref, 30110), 30110 - 8483);
      expect(meetingAtSound(ref, 4500), 4500);
      expect(meetingAtSound(ref, 20343), 28826);
      expect(meetingAtSound(ref, 30110 - 8483), 30110);
      final markdown = meetingMarkdown(ref);
      expect(markdown, contains('[0:21] The others: Agreed.'));
      expect(markdown, contains('[0:20] Not recorded · 8 sec'));
      expect(
        meetingMarkdown(_ref(outline: _outline)),
        contains('- [15:51] Launch on Fri 22 Jan, not the 15th'),
      );
    });

    test('due days read as a person says them', () {
      final today = DateTime(2027, 1, 8);
      expect(meetingDue('2027-01-08', today), 'Today');
      expect(meetingDue('2027-01-09', today), 'Tomorrow');
      expect(meetingDue('2027-01-11', today), 'Mon 11 Jan');
      expect(meetingDue('2028-01-11', today), 'Tue 11 Jan 2028');
    });
  });

  group('the Transcript panel', () {
    late _Backend backend;
    setUp(() => backend = _Backend());

    Widget panel(
      NoteMeetingRef ref, {
      int? atMs,
      MeetingTracks? tracks,
      int? keptDays = 30,
    }) => SizedBox(
      width: LayoutPrefs.defaultTranscriptPanelWidth,
      height: 700,
      child: MeetingTranscript(
        ref: ref,
        atMs: atMs,
        thisDevice: _device,
        sound: (_) async => tracks,
        player: () => MeetingPlayer(backend: () => backend),
        keptDays: keptDays,
        onClose: () {},
      ),
    );

    MeetingTracks tracks() => MeetingTracks(
      folder: Directory('/nowhere'),
      startedAt: DateTime(2027, 1, 8, 10, 15),
      call: File('/nowhere/call.m4a'),
      room: null,
      callPieces: const [
        MeetingPiece(
          Duration(milliseconds: 247),
          Duration(milliseconds: 20096),
        ),
        MeetingPiece(
          Duration(milliseconds: 28826),
          Duration(milliseconds: 29904),
        ),
      ],
      roomPieces: const [],
    );

    testWidgets('who said what, and when, with what wasn’t recorded', (
      tester,
    ) async {
      await pump(tester, panel(_ref()));
      await tester.pumpAndSettle();
      expect(find.text('You'), findsOneWidget);
      expect(find.text('The others'), findsNWidgets(2));
      expect(find.text('Yes, loud and clear.'), findsOneWidget);
      expect(find.text('10:15 AM · Not recorded · 8 sec'), findsOneWidget);
      expect(
        find.text(
          'The sound was kept 30 days and is gone now. The\u00A0words\u00A0stay.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('on another computer, says where the sound is', (tester) async {
      await pump(tester, panel(_ref(device: 'Studio iMac')));
      await tester.pumpAndSettle();
      expect(find.text('The sound is kept on Studio iMac.'), findsOneWidget);
      expect(backend.plays, 0);
    });

    testWidgets('its sound deleted before it was written down: says so, '
        'here and elsewhere', (tester) async {
      for (final device in [_device, 'Studio iMac']) {
        await pump(
          tester,
          panel(
            _ref(
              stage: MeetingNoteStage.soundGone,
              words: false,
              soundUntil: _until,
              device: device,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('The sound was kept 30 days and is gone now.'),
          findsOneWidget,
          reason: device,
        );
        expect(backend.plays, 0);
      }
    });

    testWidgets('waiting on another computer, says until when its sound is '
        'kept there', (tester) async {
      await withClock(Clock.fixed(DateTime(2027, 1, 8, 11)), () async {
        await pump(
          tester,
          panel(
            _ref(
              stage: MeetingNoteStage.needsSpeech,
              words: false,
              device: 'Studio iMac',
              soundUntil: _until,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            'The sound is kept on Studio iMac until Sun\u00A07\u00A0Feb.',
          ),
          findsOneWidget,
        );
      });
    });

    test('its sound counts as playing in the app until it stops, and until '
        'another opens in its place', () async {
      final player = MeetingPlayer(backend: () => backend);
      Future<bool> aloud() async {
        await pumpEventQueue();
        return inAppSound.playing.value;
      }

      expect(await player.open(tracks()), isTrue);
      expect(await aloud(), isFalse);
      await player.play();
      expect(await aloud(), isTrue);
      await player.pause();
      expect(await aloud(), isFalse);
      await player.play();
      final gone = MeetingTracks(
        folder: Directory('/nowhere'),
        startedAt: DateTime(2027, 1, 8, 10, 15),
        call: null,
        room: null,
        callPieces: const [],
        roomPieces: const [],
      );
      expect(await player.open(gone), isFalse);
      expect(await aloud(), isFalse);
      player.dispose();
    });

    test('its engine pausing by itself, as headphones coming out, shows it '
        'paused and no longer heard in the app', () async {
      final player = MeetingPlayer(backend: () => backend);
      expect(await player.open(tracks()), isTrue);
      await player.play();
      backend.aloudController.add(false);
      await pumpEventQueue();
      expect(player.playing, isFalse);
      expect(inAppSound.playing.value, isFalse);
      backend.aloudController.add(true);
      await pumpEventQueue();
      expect(player.playing, isTrue);
      expect(inAppSound.playing.value, isTrue);
      player.dispose();
    });

    testWidgets('plays from a line, in meeting time; beside the sound, the '
        'sound\'s own length and place, the stretch nothing was recorded '
        'left out (KAP-1092)', (tester) async {
      await pump(tester, panel(_ref(durationMs: 58730), tracks: tracks()));
      await tester.pumpAndSettle();
      // 58.7 s of meeting, 50 s of sound: 8.5 s weren't recorded.
      expect(find.text('0:00 of 0:50'), findsOneWidget);
      await tester.tap(find.text('Agreed. I’ll confirm with them on Monday.'));
      await tester.pump();
      expect(backend.plays, 1);
      expect(
        backend.seeks.last,
        const Duration(milliseconds: 20096 + 30110 - 28826),
      );
      // The line said 30.1 s into the meeting is 21.4 s into the sound.
      expect(find.text('0:21 of 0:50'), findsOneWidget);
      backend.positionController.add(
        const Duration(milliseconds: 20096 + 3000),
      );
      await tester.pump();
      await tester.pump();
      // 23 s into the sound, 31.8 s into the meeting: the place goes on past
      // the join where the sound does, with no jump.
      expect(find.text('0:23 of 0:50'), findsOneWidget);
      // A file a little longer than the note says stops at its length.
      backend.positionController.add(const Duration(milliseconds: 52000));
      await tester.pump();
      await tester.pump();
      expect(find.text('0:50 of 0:50'), findsOneWidget);

      // Halfway along the bar is halfway through the sound: 25.1 s, past
      // the join, 33.6 s into the meeting.
      final bar = find.byType(LinearProgressIndicator);
      await tester.tapAt(tester.getCenter(bar));
      await tester.pump();
      expect(
        backend.seeks.last,
        const Duration(milliseconds: 25124 + 8483 - 28826 + 20096),
      );
    });

    testWidgets('Copy what was said stamps each line in the sound\'s time, '
        'as the player shows it (KAP-1092)', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pump(tester, panel(_ref(durationMs: 58730), tracks: tracks()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('meeting-transcript-copy')));
      await tester.pump();
      // Said 30.1 s into the meeting, after 8.5 s off the record.
      expect(copied.single, contains('[0:21] The others: Agreed.'));
      expect(copied.single, contains('[0:04] The others: Morning'));
    });

    testWidgets('opened at a moment, it starts there', (tester) async {
      await pump(tester, panel(_ref(), tracks: tracks(), atMs: 30110));
      await tester.pumpAndSettle();
      expect(
        backend.seeks.single,
        const Duration(milliseconds: 20096 + 30110 - 28826),
      );
    });
  });
}
