import 'dart:io';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/meetings/meeting_transcript.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/side_panel.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../fake_kapy_ai.dart';
import '../support/note_driver.dart';
import '../test_fonts.dart';

/// A recording opened from its note on a computer: the panel beside the
/// note, which follows the note while the person goes on writing in it
/// (KAP-1065). A meeting's words open on the same terms.

class _Store extends LocalStore {
  _Store() : super(fileName: 'voice-panel-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

late LocalStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late ShortcutPrefs shortcuts;

final String _hash = 'ab' * 32;
const String _gap = NoteAttachmentRef.placeholder;

VoiceSummary _summary() => VoiceSummary(
  engine: 'test',
  at: 1,
  title: 'Standup',
  points: const ['Book the train for Friday.', 'Call the landlord.'],
);

VoiceTranscript _transcript() => VoiceTranscript(
  lang: 'en',
  engine: 'test',
  at: 1,
  segments: const [
    TranscriptSegment(s: 0, e: 2000, t: 'We ship the export fix today.'),
    TranscriptSegment(s: 30000, e: 32000, t: 'I will book the train.'),
  ],
);

NoteVoiceRef _recording(int offset, {bool words = true}) => NoteVoiceRef(
  offset: offset,
  hash: _hash,
  key: Uint8List(32),
  bytes: 3,
  durationMs: 60000,
  transcript: words ? _transcript() : null,
  summary: words ? _summary() : null,
);

/// Two people's words, whose names the person can change.
VoiceTranscript _twoSpeaking() => VoiceTranscript(
  lang: 'en',
  engine: 'test',
  at: 1,
  segments: const [
    TranscriptSegment(s: 0, e: 2000, t: 'We ship today.', speaker: 0),
    TranscriptSegment(s: 3000, e: 5000, t: 'I will book it.', speaker: 1),
  ],
);

/// A note named [title] with a recording on the line under its title.
String _noteWithRecording(String title, {bool words = true}) {
  final note = notes.create();
  notes.updateDocument(note.id, '$title\n$_gap\nAfter', const [], [
    _recording(title.length + 1, words: words),
  ]);
  return note.id;
}

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  TargetPlatform platform = TargetPlatform.macOS,
  bool sidebar = false,
  KapyAi? kapyAi,
  bool tasks = false,
  HiddenNotesGate? hiddenNotesGate,
  VoicePlayer? player,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  store.data[Onboarding.setupKey] = true;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await notes.load();
  TaskLibrary? library;
  if (tasks) {
    library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await library.load();
  }
  prefs.load();
  if (prefs.sidebarVisible != sidebar) prefs.toggleSidebar();
  shortcuts.load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      kapyAi: kapyAi,
      tasks: library,
      hiddenNotesGate: hiddenNotesGate,
      player: player,
    ),
  );
  await tester.pumpAndSettle();
}

/// A sound engine that plays nothing, and counts what it is told.
class _QuietBackend implements VoicePlayerBackend {
  final _positions = StreamController<Duration>.broadcast();
  final _completions = StreamController<void>.broadcast();
  int stops = 0;

  @override
  Future<Duration?> load(File file) async => const Duration(minutes: 1);
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> stop() async => stops++;
  @override
  Stream<Duration> get positions => _positions.stream;
  @override
  Stream<void> get completions => _completions.stream;
  @override
  Stream<bool> get aloud => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

/// Hidden Notes that open without asking.
class _OpenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

Finder get _panel => find.byType(VoiceNoteView);

/// The chip of the recording in the note on screen, by what it is called.
Future<void> _openChip(WidgetTester tester, [String name = 'Standup']) async {
  await tester.tap(
    find.descendant(of: find.byType(NoteVoiceChip), matching: find.text(name)),
  );
  await tester.pumpAndSettle();
}

final String _meetingHash = 'meeting-20270108T101500-a9ee088e';

/// A note named [title] with a meeting on the line under its title, whose
/// one decision opens its words.
String _noteWithMeeting(String title) {
  final note = notes.create();
  notes.updateDocument(note.id, '$title\n$_gap\nAfter', const [], [
    NoteMeetingRef(
      offset: title.length + 1,
      hash: _meetingHash,
      key: Uint8List(32),
      startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
      durationMs: 42 * 60000,
      stage: MeetingNoteStage.done,
      transcript: _transcript(),
      outline: MeetingOutline(
        engine: 'test',
        at: 1,
        summary: 'The launch moves a week.',
        decisions: const [MeetingMoment(30000, 'Launch on Friday')],
      ),
    ),
  ]);
  return note.id;
}

Finder get _meeting => find.byType(MeetingTranscript);

Future<void> _openMeeting(WidgetTester tester) async {
  await tester.tap(find.text('Launch on Friday'));
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, ShortcutAction action) async {
  final binding = shortcuts.bindingFor(action)!;
  final held = [
    if (binding.meta) LogicalKeyboardKey.metaLeft,
    if (binding.control) LogicalKeyboardKey.controlLeft,
    if (binding.alt) LogicalKeyboardKey.altLeft,
    if (binding.shift) LogicalKeyboardKey.shiftLeft,
  ];
  for (final key in held) {
    await tester.sendKeyDownEvent(key);
  }
  await tester.sendKeyDownEvent(binding.logicalKey);
  await tester.sendKeyUpEvent(binding.logicalKey);
  for (final key in held.reversed) {
    await tester.sendKeyUpEvent(key);
  }
  await tester.pumpAndSettle();
}

/// The note's words, without the empty lines the editor keeps at its end.
String _body(String id) => notes.byId(id)!.body.trimRight();

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    store = _Store();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('a recording in Hidden Notes goes with them when they lock, '
      'and never stays beside another note', (tester) async {
    _noteWithRecording('Plain');
    final secret = _noteWithRecording('Secret');
    notes.hide(secret);
    await _pump(tester, sidebar: true, hiddenNotesGate: _OpenGate());
    await _press(tester, ShortcutAction.toggleHiddenFolder);
    expect(find.text('Secret'), findsWidgets);
    await _openChip(tester);
    expect(_panel, findsOneWidget);

    // A computer's window put away locks Hidden Notes.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Secret'), findsNothing);
    expect(_panel, findsNothing, reason: 'what Hidden Notes hold is put away');
  }, variant: mac);

  for (final archive in [false, true]) {
    for (final panel in [false, true]) {
      testWidgets('a recording from Hidden Notes, played from '
          '${panel ? 'the panel beside its note' : 'its note'}, stops '
          'when they lock${archive ? ' by going to Archive' : ''}', (
        tester,
      ) async {
        final backend = _QuietBackend();
        final player = VoicePlayer(
          backend: backend,
          files: (_) async => File('recording.m4a'),
        );
        notes.updateDocument(notes.create().id, 'Plain', const [], const []);
        final secret = _noteWithRecording('Secret');
        notes.hide(secret);
        await _pump(
          tester,
          sidebar: true,
          hiddenNotesGate: _OpenGate(),
          player: player,
        );
        await _press(tester, ShortcutAction.toggleHiddenFolder);
        expect(find.text('Secret'), findsWidgets);
        if (panel) await _openChip(tester);
        await tester.tap(
          panel
              ? find.descendant(of: _panel, matching: find.byTooltip('Play'))
              : find
                    .descendant(
                      of: find.byType(NoteVoiceChip),
                      matching: find.bySemanticsLabel('Play'),
                    )
                    .first,
        );
        await tester.pumpAndSettle();
        expect(player.playing, isTrue);
        expect(player.activeHash, _hash);

        if (archive) {
          // Archive, as Recently deleted, a day's entry or a note made outside
          // them, leaves Hidden Notes without their way out.
          await _press(tester, ShortcutAction.showArchive);
        } else {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pumpAndSettle();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        await tester.pumpAndSettle();

        // The player lets go of the engine's streams on the real event loop,
        // which a widget test's clock doesn't turn.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(find.text('Secret'), findsNothing);
        expect(
          _panel,
          findsNothing,
          reason: 'what Hidden Notes hold is put away',
        );
        expect(player.playing, isFalse, reason: 'it says nothing more aloud');
        expect(player.activeHash, isNull);
        expect(backend.stops, greaterThan(0));
        // Released here: the test binding looks for timers before tearDowns.
        player.dispose();
      }, variant: mac);
    }
  }

  testWidgets('opens beside the note, which stays in view and keeps the '
      'keyboard', (tester) async {
    _noteWithRecording('Monday');
    await _pump(tester);
    await tester.showNoteKeyboard();
    final focus = tester.widget<NoteField>(noteField).focusNode;
    expect(focus.hasFocus, isTrue);

    await _openChip(tester);
    expect(_panel, findsOneWidget);
    expect(tester.widget<VoiceNoteView>(_panel).asSheet, isFalse);
    expect(find.byType(Dialog), findsNothing);
    expect(
      tester.getRect(_panel).left,
      greaterThanOrEqualTo(tester.getRect(noteField).right),
      reason: 'beside the note, not over it',
    );
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.text('Insert summary'), findsOneWidget);
    expect(focus.hasFocus, isTrue, reason: 'typing stays in the note');
    expect(tester.takeException(), isNull);
  }, variant: mac);

  testWidgets('Insert and Delete find the recording where typing above it '
      'has moved it, and Insert leaves the panel open', (tester) async {
    final id = _noteWithRecording('Monday');
    await _pump(tester);
    await _openChip(tester);

    await tester.showNoteKeyboard();
    final before = NoteDriver(tester).value.text;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: 'Typed above\n$before',
        selection: const TextSelection.collapsed(offset: 12),
      ),
    );
    await tester.pumpAndSettle();
    expect(_body(id), 'Typed above\nMonday\n$_gap\nAfter');

    await tester.tap(find.text('Insert summary'));
    await tester.pumpAndSettle();
    expect(
      _body(id),
      'Typed above\nMonday\n$_gap\n'
      '• Book the train for Friday.\n• Call the landlord.\nAfter',
    );
    expect(_panel, findsOneWidget, reason: 'the words are seen landing');

    await tester.tap(find.byKey(const ValueKey('voice-panel-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete voice note'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(
      _body(id),
      'Typed above\nMonday\n\n'
      '• Book the train for Friday.\n• Call the landlord.\nAfter',
    );
    expect(notes.byId(id)!.attachments, isEmpty);
    expect(_panel, findsNothing);
  }, variant: mac);

  testWidgets("Insert goes into the recording's own note after a switch to "
      'another tab, which comes back to show it', (tester) async {
    final other = notes.create(body: 'Other note').id;
    final id = _noteWithRecording('Monday');
    await _pump(tester, sidebar: true);
    expect(NoteDriver(tester).value.text, startsWith('Monday'));
    await tester.tap(
      find.widgetWithText(NoteRow, 'Other note'),
      buttons: kMiddleMouseButton,
    );
    await tester.pumpAndSettle();
    await _openChip(tester);

    final row = tester.widget<NoteTabRow>(find.byType(NoteTabRow));
    final tab = row.tabs.firstWhere((tab) => tab.title == 'Other note');
    await tester.tap(find.byKey(ValueKey('note-tab-${tab.id}')));
    await tester.pumpAndSettle();
    expect(NoteDriver(tester).value.text.trimRight(), 'Other note');
    expect(_panel, findsOneWidget);

    await tester.tap(find.text('Insert summary'));
    await tester.pumpAndSettle();
    expect(_body(other), 'Other note');
    expect(
      _body(id),
      'Monday\n$_gap\n• Book the train for Friday.\n• Call the landlord.\nAfter',
    );
    expect(NoteDriver(tester).value.text, startsWith('Monday'));
  }, variant: mac);

  testWidgets('a transcript and a summary that arrive while it is open show '
      'there', (tester) async {
    final id = _noteWithRecording('Monday', words: false);
    await _pump(tester);
    await _openChip(tester, 'Voice note');
    expect(find.text('No transcript yet.'), findsOneWidget);

    notes.updateAttachment(
      id,
      _hash,
      (ref) => (ref as NoteVoiceRef).copyWith(transcript: _transcript()),
    );
    await tester.pumpAndSettle();
    expect(find.text('No transcript yet.'), findsNothing);
    expect(
      find.descendant(
        of: _panel,
        matching: find.textContaining('We ship the export fix today.'),
      ),
      findsOneWidget,
    );

    notes.updateAttachment(
      id,
      _hash,
      (ref) => (ref as NoteVoiceRef).copyWith(summary: _summary()),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _panel, matching: find.text('Standup')),
      findsOneWidget,
    );
    expect(find.text('Insert summary'), findsOneWidget);
    expect(find.textContaining('Book the train for Friday.'), findsOneWidget);
  }, variant: mac);

  testWidgets('a recording deleted while it is open takes the panel with it', (
    tester,
  ) async {
    final id = _noteWithRecording('Monday');
    await _pump(tester);
    final page = tester.getRect(noteField).width;
    await _openChip(tester);
    expect(_panel, findsOneWidget);
    expect(tester.getRect(noteField).width, lessThan(page));

    // As a sync from another device does.
    notes.updateDocument(id, 'Monday\nAfter', const [], const []);
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
    expect(
      tester.getRect(noteField).width,
      page,
      reason: 'the pane goes too, and the note has its width back',
    );
    expect(tester.takeException(), isNull);
  }, variant: mac);

  testWidgets('the same chip again closes it, and so does Escape from the '
      'note, after the search it has open', (tester) async {
    _noteWithRecording('Monday');
    await _pump(tester);
    await _openChip(tester);
    await _openChip(tester);
    expect(_panel, findsNothing);

    await _openChip(tester);
    await tester.tap(find.text('Transcript'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search transcript'));
    await tester.pumpAndSettle();
    expect(find.text('Find in transcript'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Find in transcript'), findsNothing);
    expect(_panel, findsOneWidget, reason: 'one press, one thing');

    await tester.showNoteKeyboard();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
  }, variant: mac);

  testWidgets("it takes Kapy AI's place, gives it back on ✕, and gives way "
      'to it for good', (tester) async {
    kapyAiAvailable = true;
    final ai = FakeKapyAi();
    _noteWithRecording('Monday');
    await _pump(tester, kapyAi: ai);
    final kapy = find.byKey(const ValueKey('kapy-ai-panel'));
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
    expect(kapy, findsOneWidget);

    await _openChip(tester);
    expect(_panel, findsOneWidget);
    expect(kapy, findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
    expect(kapy, findsOneWidget, reason: 'what it replaced comes back');

    await _openChip(tester);
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
    expect(kapy, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
    expect(kapy, findsNothing);
    expect(_panel, findsNothing, reason: 'Kapy AI took its place for good');
  }, variant: mac);

  testWidgets('its edge drags it wider for a long transcript, and it opens '
      'at that width next time, never leaving the page narrower than Kapy '
      "AI's panel", (tester) async {
    _noteWithRecording('Monday');
    await _pump(tester);
    await _openChip(tester);
    expect(tester.getRect(_panel).width, closeTo(380 - 8, 0.5));

    final edge = find.byKey(const ValueKey('side-panel-edge'));
    await tester.drag(edge, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(prefs.transcriptPanelWidth, 500);
    expect(tester.getRect(_panel).width, closeTo(500 - 8, 0.5));

    await _openChip(tester);
    await _openChip(tester);
    expect(tester.getRect(_panel).width, closeTo(500 - 8, 0.5));

    tester.view.physicalSize = const Size(820, 900);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget, reason: 'still beside');
    final page = tester.getRect(_panel).left;
    expect(tester.getRect(_panel).width, lessThan(500 - 8));
    expect(
      page,
      greaterThanOrEqualTo(380),
      reason: 'the page keeps at least the width of Kapy AI\'s panel',
    );
  }, variant: mac);

  testWidgets('in a narrow window it lies over the whole page, with Back to '
      'note as the way back', (tester) async {
    _noteWithRecording('Monday');
    await _pump(tester, size: const Size(700, 800));
    await _openChip(tester);
    expect(_panel, findsOneWidget);
    expect(find.byTooltip('Back to note'), findsOneWidget);
    expect(find.byTooltip('Close'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Back to note'));
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
  }, variant: mac);

  testWidgets('it stands aside while Tasks has the page, and comes back '
      'with the notes', (tester) async {
    _noteWithRecording('Monday');
    await _pump(tester, tasks: true);
    await _openChip(tester);
    expect(_panel, findsOneWidget);

    await _press(tester, ShortcutAction.showTasks);
    expect(_panel, findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await _press(tester, ShortcutAction.showNotes);
    expect(_panel, findsOneWidget, reason: 'Escape on Tasks left it be');
  }, variant: mac);

  group("a meeting's words", () {
    testWidgets('open beside the note from 760 wide, and stand aside while '
        'Tasks has the page', (tester) async {
      _noteWithMeeting('Planning');
      await _pump(tester, size: const Size(900, 800), tasks: true);
      await _openMeeting(tester);
      expect(_meeting, findsOneWidget);
      expect(
        tester.getRect(_meeting).left,
        greaterThanOrEqualTo(tester.getRect(noteField).right),
        reason: 'beside the note, not over it',
      );
      expect(find.byTooltip('Back to note'), findsNothing);

      await _press(tester, ShortcutAction.showTasks);
      expect(_meeting, findsNothing);
      await _press(tester, ShortcutAction.showNotes);
      expect(_meeting, findsOneWidget);
    }, variant: mac);

    testWidgets('lie over the whole page of a narrower window, with Back to '
        'note as the way back', (tester) async {
      _noteWithMeeting('Planning');
      await _pump(tester, size: const Size(700, 800));
      await _openMeeting(tester);
      expect(_meeting, findsOneWidget);
      expect(find.byTooltip('Back to note'), findsOneWidget);
      expect(find.byTooltip('Close'), findsNothing);
      await tester.tap(find.byTooltip('Back to note'));
      await tester.pumpAndSettle();
      expect(_meeting, findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets("take Kapy AI's place and give it back on ✕, even by way of "
        "a recording's", (tester) async {
      kapyAiAvailable = true;
      final ai = FakeKapyAi();
      final id = _noteWithMeeting('Planning');
      notes.updateDocument(id, 'Planning\n$_gap\nAfter\n$_gap', const [], [
        ...notes.byId(id)!.attachments,
        _recording(17),
      ]);
      await _pump(tester, kapyAi: ai);
      final kapy = find.byKey(const ValueKey('kapy-ai-panel'));
      await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
      await tester.pumpAndSettle();
      expect(kapy, findsOneWidget);

      await _openMeeting(tester);
      expect(_meeting, findsOneWidget);
      expect(kapy, findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(_meeting, findsNothing);
      expect(kapy, findsOneWidget, reason: 'what it replaced comes back');

      await _openMeeting(tester);
      await _openChip(tester);
      expect(_meeting, findsNothing);
      expect(_panel, findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(kapy, findsOneWidget, reason: 'one visit, however many stops');
    }, variant: mac);

    testWidgets("drag to the width a recording's words open at too", (
      tester,
    ) async {
      final id = _noteWithMeeting('Planning');
      notes.updateDocument(id, 'Planning\n$_gap\nAfter\n$_gap', const [], [
        ...notes.byId(id)!.attachments,
        _recording(17),
      ]);
      await _pump(tester);
      await _openMeeting(tester);
      expect(tester.getRect(_meeting).width, closeTo(380 - 8, 0.5));

      await tester.drag(
        find.byKey(const ValueKey('side-panel-edge')),
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();
      expect(prefs.transcriptPanelWidth, 500);
      expect(tester.getRect(_meeting).width, closeTo(500 - 8, 0.5));

      await _openChip(tester);
      expect(tester.getRect(_panel).width, closeTo(500 - 8, 0.5));
    }, variant: mac);
  });

  testWidgets("a long name takes a second line, and the light panel's "
      'waveform reads on its grey', (tester) async {
    const name = 'Launch planning with Arjun and Priya for the store pictures';
    final id = notes.create().id;
    notes.updateDocument(id, 'Monday\n$_gap\nAfter', const [], [
      _recording(7).copyWith(
        summary: VoiceSummary(
          engine: 'test',
          at: 1,
          title: name,
          points: const ['Book the train.'],
        ),
      ),
    ]);
    await _pump(tester);
    await tester.tap(find.byType(NoteVoiceChip));
    await tester.pumpAndSettle();

    final title = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byType(SidePanelHeader),
        matching: find.text(name),
      ),
    );
    expect(title.didExceedMaxLines, isFalse, reason: 'the whole name shows');
    expect(title.size.height, greaterThan(30), reason: 'on two lines');

    final palette = tester.element(_panel).palette;
    final wave = tester
        .widgetList<CustomPaint>(
          find.descendant(of: _panel, matching: find.byType(CustomPaint)),
        )
        .map((paint) => paint.painter)
        .whereType<VoiceWaveformPainter>()
        .single;
    double contrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    expect(
      contrast(wave.unplayed, palette.sidebarBackground),
      greaterThanOrEqualTo(2),
    );
    expect(
      contrast(wave.played, palette.sidebarBackground),
      greaterThanOrEqualTo(2),
    );
  }, variant: mac);

  for (final (platform, words) in [
    (TargetPlatform.macOS, 'Click a name to change it.'),
    (TargetPlatform.iOS, 'Tap a name to change it.'),
  ]) {
    testWidgets('speakers\' names change with a ${words.split(' ').first}', (
      tester,
    ) async {
      final id = notes.create().id;
      notes.updateDocument(id, 'Monday\n$_gap\nAfter', const [], [
        _recording(7).copyWith(transcript: _twoSpeaking()),
      ]);
      await _pump(
        tester,
        platform: platform,
        size: platform == TargetPlatform.iOS
            ? const Size(390, 844)
            : const Size(1440, 900),
      );
      await _openChip(tester);
      await tester.tap(find.text('Transcript'));
      await tester.pumpAndSettle();
      expect(find.text(words), findsOneWidget);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a phone keeps its sheet', (tester) async {
    _noteWithRecording('Monday');
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
    );
    await _openChip(tester);
    expect(_panel, findsOneWidget);
    expect(tester.widget<VoiceNoteView>(_panel).asSheet, isTrue);
    expect(find.byTooltip('Back to note'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group('a recording in Kapy AI’s answer, on a phone', () {
    final iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
    final kapySheet = find.byKey(const ValueKey('kapy-ai-sheet'));
    final inAnswer = find.byKey(ValueKey('kapy-ai-recording-$_hash'));

    /// The app on a phone with [open] on screen and Kapy AI's sheet over it,
    /// its answer showing the recording in [recordingNote].
    Future<void> answered(
      WidgetTester tester, {
      required String recordingNote,
      required String open,
    }) async {
      kapyAiAvailable = true;
      final ref = notes
          .byId(recordingNote)!
          .attachments
          .whereType<NoteVoiceRef>()
          .single;
      final ai = FakeKapyAi(pro: true)
        ..set(model: KapyModel.cloud)
        ..mediaFor = (handle) => handle == 'media/$recordingNote/$_hash'
            ? AnswerNoteMedia(
                noteId: recordingNote,
                noteTitle: 'Monday',
                ref: ref,
              )
            : null;
      await _pump(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
        kapyAi: ai,
      );
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(NoteRow, open));
      await tester.pumpAndSettle();
      expect(NoteDriver(tester).value.text, startsWith(open));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-note-pill-ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sum it up'));
      await tester.pumpAndSettle();
      final at = DateTime(2027, 1, 8, 10);
      ai.set(
        answering: false,
        current: KapyChat(
          id: 'c1',
          title: 'Standup',
          createdAt: at,
          updatedAt: at,
          model: KapyModel.cloud,
          messages: [
            KapyMessage(
              id: 'q',
              role: KapyRole.user,
              text: 'What did I say at the standup?',
              at: at,
            ),
            KapyMessage(
              id: 'a',
              role: KapyRole.assistant,
              text:
                  'You said you would book the train. Here’s the '
                  'recording:\n\n![the standup](kapy:media/$recordingNote/$_hash)',
              at: at,
              model: KapyModel.cloud,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(kapySheet, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(inAnswer), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: inAnswer, matching: find.text('Standup')),
      );
      await tester.pumpAndSettle();
      expect(_panel, findsOneWidget);
      expect(tester.widget<VoiceNoteView>(_panel).asSheet, isTrue);
    }

    testWidgets('Insert into another note puts the sheet away first, and '
        'that note opens with the words in it', (tester) async {
      final monday = _noteWithRecording('Monday');
      final other = notes.create(body: 'Other note').id;
      await answered(tester, recordingNote: monday, open: 'Other note');

      await tester.tap(find.text('Insert summary'));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(kapySheet, findsNothing, reason: 'the change is seen');
      expect(_body(other), 'Other note');
      expect(
        _body(monday),
        'Monday\n$_gap\n• Book the train for Friday.\n• Call the landlord.\nAfter',
      );
      expect(NoteDriver(tester).value.text, startsWith('Monday'));
      expect(tester.takeException(), isNull);
    }, variant: iPhone);

    testWidgets('Delete from another note does the same', (tester) async {
      final monday = _noteWithRecording('Monday');
      notes.create(body: 'Other note');
      await answered(tester, recordingNote: monday, open: 'Other note');

      await tester.tap(
        find.descendant(of: _panel, matching: find.byTooltip('More')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('voice-more-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(kapySheet, findsNothing);
      expect(notes.byId(monday)!.attachments, isEmpty);
      expect(NoteDriver(tester).value.text, startsWith('Monday'));
      expect(tester.takeException(), isNull);
    }, variant: iPhone);

    testWidgets('Insert into the note under the sheet leaves the sheet where '
        'it is', (tester) async {
      final monday = _noteWithRecording('Monday');
      notes.create(body: 'Other note');
      await answered(tester, recordingNote: monday, open: 'Monday');

      await tester.tap(find.text('Insert summary'));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(kapySheet, findsOneWidget);
      expect(
        _body(monday),
        'Monday\n$_gap\n• Book the train for Friday.\n• Call the landlord.\nAfter',
      );
    }, variant: iPhone);
  });

  testWidgets('on a computer, Insert from a recording in Kapy AI’s answer '
      'opens its note as before', (tester) async {
    kapyAiAvailable = true;
    final monday = _noteWithRecording('Monday');
    final other = notes.create(body: 'Other note').id;
    final ref = notes
        .byId(monday)!
        .attachments
        .whereType<NoteVoiceRef>()
        .single;
    final at = DateTime(2027, 1, 8, 10);
    final ai = FakeKapyAi(pro: true)
      ..set(
        model: KapyModel.cloud,
        current: KapyChat(
          id: 'c1',
          title: 'Standup',
          createdAt: at,
          updatedAt: at,
          model: KapyModel.cloud,
          messages: [
            KapyMessage(
              id: 'q',
              role: KapyRole.user,
              text: 'What did I say at the standup?',
              at: at,
            ),
            KapyMessage(
              id: 'a',
              role: KapyRole.assistant,
              text: '![the standup](kapy:media/$monday/$_hash)',
              at: at,
              model: KapyModel.cloud,
            ),
          ],
        ),
      )
      ..mediaFor = (handle) => handle == 'media/$monday/$_hash'
          ? AnswerNoteMedia(noteId: monday, noteTitle: 'Monday', ref: ref)
          : null;
    await _pump(tester, kapyAi: ai);
    expect(NoteDriver(tester).value.text, startsWith('Other note'));
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
    final inAnswer = find.byKey(ValueKey('kapy-ai-recording-$_hash'));
    await tester.tap(
      find.descendant(of: inAnswer, matching: find.text('Standup')),
    );
    await tester.pumpAndSettle();
    expect(_panel, findsOneWidget);
    expect(tester.widget<VoiceNoteView>(_panel).asSheet, isFalse);

    await tester.tap(find.text('Insert summary'));
    await tester.pumpAndSettle();
    expect(_body(other), 'Other note');
    expect(
      _body(monday),
      'Monday\n$_gap\n• Book the train for Friday.\n• Call the landlord.\nAfter',
    );
    expect(NoteDriver(tester).value.text, startsWith('Monday'));
    expect(_panel, findsOneWidget, reason: 'beside the note, as before');
  }, variant: mac);
}
