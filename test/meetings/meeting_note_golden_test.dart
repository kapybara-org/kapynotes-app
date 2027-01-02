import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/highlight.dart';
import 'package:kapy_notes/core/editor_font.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';
import 'package:kapy_notes/meetings/meeting_player.dart';
import 'package:kapy_notes/ui/calendar/meeting_line.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/meetings/meeting_block.dart';
import 'package:kapy_notes/ui/meetings/meeting_transcript.dart';
import 'package:kapy_notes/ui/note_day_scope.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';

const _p = NoteAttachmentRef.placeholder;
const _mac = 'Sanjay’s MacBook Air';
final _start = DateTime(2027, 1, 8, 10, 15);
final _now = DateTime(2027, 1, 8, 11);

const _said = [
  (
    9,
    1,
    'The store pictures still show the old sidebar. If we ship on the fifteenth they’ll be wrong.',
  ),
  (10, 0, 'Can we redo them in a week?'),
  (
    11,
    1,
    'If Arjun has them by Thursday, I can ask the store for the twenty-second.',
  ),
  (12, 1, 'Thursday works for me.'),
  (16, 0, 'Then let’s move the launch to the twenty-second.'),
  (17, 1, 'Agreed. I’ll confirm with them on Monday.'),
  (30, 0, 'And the price stays as it is.'),
];

NoteMeetingRef _ref({
  MeetingNoteStage stage = MeetingNoteStage.done,
  bool outline = true,
  bool words = true,
  int offset = 0,
  String device = _mac,
}) => NoteMeetingRef(
  offset: offset,
  hash: 'meeting-20270108T101500-a9ee088e',
  key: Uint8List(32),
  startedAt: _start.millisecondsSinceEpoch,
  durationMs: 42 * 60000 + 10000,
  stage: stage,
  gaps: const [(22 * 60000, 3 * 60000)],
  device: device,
  transcript: words
      ? VoiceTranscript(
          lang: 'en',
          engine: 'e',
          at: 1,
          segments: [
            for (final (minute, speaker, line) in _said)
              TranscriptSegment(
                s: minute * 60000,
                e: minute * 60000 + 4000,
                t: line,
                speaker: speaker,
              ),
          ],
        )
      : null,
  outline: outline
      ? MeetingOutline(
          engine: 'cloud',
          at: 1,
          summary:
              'Launch moves a week, to Fri 22 Jan, so the store pictures can '
              'show the new sidebar. The price stays as it is. Priya confirms '
              'the new date with the store on Monday; Arjun redoes the '
              'pictures by Thursday.',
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
            MeetingTodo(
              'Redo the store pictures with the new sidebar',
              who: 'Arjun',
              due: '2027-01-14',
            ),
            MeetingTodo(
              'Send Priya the new screenshots',
              who: 'You',
              due: '2027-01-08',
              task: 'task-1',
            ),
          ],
          timeline: const [
            MeetingMoment(0, 'Where the launch stands'),
            MeetingMoment(
              9 * 60000,
              'The store pictures still show the old sidebar',
            ),
            MeetingMoment(16 * 60000, 'Launch moves to Fri 22 Jan'),
            MeetingMoment(29 * 60000, 'The price stays'),
            MeetingMoment(37 * 60000, 'Who does what by when'),
          ],
        )
      : null,
);

class _Backend implements VoicePlayerBackend {
  final positionController = StreamController<Duration>.broadcast();
  @override
  Future<Duration?> load(File file) async =>
      const Duration(minutes: 39, seconds: 10);
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setSpeed(double value) async {}
  @override
  Future<void> stop() async {}
  @override
  Stream<Duration> get positions => positionController.stream;
  @override
  Stream<void> get completions => const Stream.empty();
  @override
  Stream<bool> get aloud => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

MeetingTracks _tracks() => MeetingTracks(
  folder: Directory('/nowhere'),
  startedAt: _start,
  call: File('/nowhere/call.m4a'),
  room: null,
  callPieces: const [
    MeetingPiece(Duration.zero, Duration(minutes: 22)),
    MeetingPiece(Duration(minutes: 25), Duration(minutes: 17, seconds: 10)),
  ],
  roomPieces: const [],
);

void main() {
  setUpAll(loadTestFonts);
  setUp(() => RegionTime.current.value = const RegionTime(use24Hour: false));
  tearDown(() {
    RegionTime.current.value = const RegionTime();
    AppPlatform.debugTargetPlatformOverride = null;
  });

  Widget scoped(Widget child, {String thisDevice = _mac}) => MeetingNoteScope(
    openTranscript: (_, _, {atMs}) {},
    addTodos: (_, _, _) async {},
    thisDevice: () => thisDevice,
    setUpSpeech: () {},
    child: child,
  );

  Future<void> window(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(1440, 900),
    Brightness brightness = Brightness.light,
    bool settle = true,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        home: Scaffold(body: child),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets('the meeting’s note beside its words, ${brightness.name}', (
      tester,
    ) async {
      final engine = CalcEngine();
      final store = BlobStore(
        directory: Directory.systemTemp.createTempSync('meeting-golden'),
      );
      final days = NoteDayStore(MemoryLocalStore(), now: () => _now)
        ..setMeeting(
          'n',
          NoteMeeting(
            source: MeetingSource.google,
            calendar: 'work',
            event: 'sync',
            title: 'Weekly design sync',
            start: _start.millisecondsSinceEpoch,
            end: DateTime(2027, 1, 8, 10, 57).millisecondsSinceEpoch,
            people: const [
              MeetingPerson(name: 'Arjun Mehta', email: 'a@example.com'),
              MeetingPerson(name: 'Priya Shah', email: 'p@example.com'),
            ],
          ),
        );
      final backend = _Backend();
      await withClock(Clock.fixed(_now), () async {
        await window(
          tester,
          brightness: brightness,
          NoteDayScope(
            days: days,
            child: MeetingLineScope(
              open: (_, _) {},
              colorOf: (_) => const Color(0xFF5B7FD6),
              child: scoped(
                Row(
                  children: [
                    Expanded(
                      child: NoteEditor(
                        noteId: 'n',
                        initialBody:
                            'Weekly design sync\n$_p\nMy own notes from the call',
                        initialAttachments: [_ref(offset: 19)],
                        images: store,
                        engine: engine,
                        highlighter: Highlighter(engine.registry),
                        resultsVisible: true,
                        writingFont: WritingFont.handwritten,
                        shortcuts: ShortcutPrefs(MemoryLocalStore())..load(),
                        lastUpdatedAt: DateTime(2027, 1, 8, 10, 57),
                        now: () => _now,
                        onDocumentChanged: (_, _, _, _) {},
                        onSettingsPressed: () {},
                      ),
                    ),
                    SizedBox(
                      width: LayoutPrefs.defaultTranscriptPanelWidth,
                      child: MeetingTranscript(
                        ref: _ref(),
                        atMs: 16 * 60000,
                        thisDevice: _mac,
                        sound: (_) async => _tracks(),
                        player: () => MeetingPlayer(backend: () => backend),
                        keptDays: 30,
                        onClose: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('meeting-play')));
        backend.positionController.add(const Duration(minutes: 16, seconds: 2));
        await tester.pumpAndSettle();
      });
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/meeting_note_${brightness.name}.png'),
      );
    });
  }

  testWidgets('the meeting’s note as it is written', (tester) async {
    Widget one(String label, NoteMeetingRef ref, {String device = _mac}) =>
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 11)),
              const SizedBox(height: 6),
              scoped(
                SizedBox(
                  width: 560,
                  child: MeetingBlock(ref: ref, noteId: 'n', width: 560),
                ),
                thisDevice: device,
              ),
            ],
          ),
        );
    await window(
      tester,
      size: const Size(1240, 900),
      settle: false,
      Wrap(
        children: [
          one(
            'Writing the words, on the Mac',
            _ref(stage: MeetingNoteStage.words, outline: false, words: false),
          ),
          one(
            'Writing the words, on a phone',
            _ref(stage: MeetingNoteStage.words, outline: false, words: false),
            device: 'Sanjay’s iPhone',
          ),
          one(
            'Writing the summary',
            _ref(stage: MeetingNoteStage.outline, outline: false),
          ),
          one('Without Kapy AI', _ref(outline: false)),
          one(
            'Waiting to be set up',
            _ref(
              stage: MeetingNoteStage.needsSpeech,
              outline: false,
              words: false,
            ),
          ),
          one(
            'Waiting, on a phone',
            _ref(
              stage: MeetingNoteStage.needsSpeech,
              outline: false,
              words: false,
            ),
            device: 'Sanjay’s iPhone',
          ),
          one(
            'A silent call',
            _ref(
              stage: MeetingNoteStage.nothingSaid,
              outline: false,
              words: false,
            ),
          ),
          one(
            'Given up on the words',
            _ref(
              stage: MeetingNoteStage.unwritten,
              outline: false,
              words: false,
            ),
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/meeting_note_states.png'),
    );
  });

  testWidgets('to-dos: Add on a row, In Tasks, and what is said', (
    tester,
  ) async {
    await withClock(Clock.fixed(_now), () async {
      await window(
        tester,
        size: const Size(700, 760),
        Builder(
          builder: (context) => Padding(
            padding: const EdgeInsets.all(24),
            child: scoped(
              SizedBox(
                width: 600,
                child: MeetingBlock(ref: _ref(), noteId: 'n', width: 600),
              ),
            ),
          ),
        ),
      );
    });
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(
        find.text('Redo the store pictures with the new sidebar'),
      ),
    );
    await tester.pumpAndSettle();
    Toast.show(tester.element(find.byType(MeetingBlock)), 'Added 2 to Tasks');
    await tester.pump(const Duration(milliseconds: 400));
    final tip = find.byWidgetPredicate(
      (widget) => widget is Tooltip && widget.message == 'In Tasks',
    );
    tester.state<TooltipState>(tip).ensureTooltipVisible();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('In Tasks'), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/meeting_note_todos.png'),
    );
  });

  testWidgets('the words where the sound isn’t', (tester) async {
    Widget panel(String device, int? keptDays) => SizedBox(
      width: LayoutPrefs.defaultTranscriptPanelWidth,
      height: 420,
      child: MeetingTranscript(
        ref: _ref(device: device),
        thisDevice: _mac,
        sound: (_) async => null,
        player: () => MeetingPlayer(backend: _Backend.new),
        keptDays: keptDays,
        onClose: () {},
      ),
    );
    await window(
      tester,
      size: const Size(1142, 420),
      Row(
        children: [
          panel(_mac, 30),
          const VerticalDivider(width: 1),
          panel(_mac, null),
          const VerticalDivider(width: 1),
          panel('Studio iMac', 30),
        ],
      ),
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/meeting_transcript_sound.png'),
    );
  });
}
