import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_draft.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_media.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_mentions.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/dictation_test.dart' show FakeMicrophone, FakeTranscriber;
import 'fake_kapy_ai.dart';
import 'post_marks.dart';
import 'test_fonts.dart';

/// Kapy AI's new chat on a phone (KAP-1068 step 3b): rich answers with the
/// person's own recording in Kapy AI's sheet, a draft's card, and the draft
/// over everything, with the system's back, the keyboard, Save as a note,
/// a change by hand, the sheet at its compact rest and Hidden Notes. Each
/// runs as an iPhone and as an Android phone, with Flutter's platform and
/// the app's both set (skills/kapynotes-devices).

final _now = DateTime(2027, 1, 9, 10, 15);
final _phones = TargetPlatformVariant(const {
  TargetPlatform.iOS,
  TargetPlatform.android,
});
final _iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _android = TargetPlatformVariant.only(TargetPlatform.android);

const _screen = Size(390, 844);
const _statusBar = 47.0;
const _homeBar = 34.0;
const _keyboard = 336.0;

const _todos = [
  'Train from Rossio at 9:11 AM',
  'Pena Palace, from 10:15 AM',
  'Moorish Castle on the walk down',
  'Lunch in the old town',
  'Monserrate, only if it is dry',
  'Train back by 6 PM',
];

const _quote = '> “Go early, before the tour buses.” From your voice note.';

String _page({bool quoted = false, String? more}) => [
  ':::page Sintra, Saturday {#s4t1}',
  for (final todo in _todos) '- [ ] $todo',
  if (quoted) ...['', _quote],
  ?more,
  ':::',
].join('\n');

KapyNoteRef _read(String id, String title) =>
    KapyNoteRef(noteId: id, title: title, edited: DateTime(2027, 1, 5));

KapyMessage _question(String id, String text) =>
    KapyMessage(id: id, role: KapyRole.user, text: text, at: _now);

KapyMessage _answer(String id, String text, {DateTime? at, bool read = true}) =>
    KapyMessage(
      id: id,
      role: KapyRole.assistant,
      text: text,
      at: at ?? DateTime(2027, 1, 9, 10, 14),
      model: KapyModel.cloud,
      read: read ? [_read('sintra', 'Sintra ideas')] : const [],
    );

/// Board 3: a question, an answer with the recording, a second question,
/// and an answer holding the draft.
List<KapyMessage> _board({String recording = 'media/sintra/r1'}) => [
  _question('q1', 'What did I say about Sintra in my voice note?'),
  _answer(
    'a1',
    'You said to skip Monserrate if it rains and go to Pena early, before '
        'the tour buses. Here’s the recording:\n\n'
        '![Sintra ideas](kapy:$recording)',
    at: DateTime(2027, 1, 9, 10, 12),
    read: false,
  ),
  _question('q2', 'Make that into a plan for the day.'),
  _answer('a2', 'Here’s Saturday, with Pena first:\n\n${_page()}'),
];

/// Board 4: the same chat, with the draft asked to quote the voice note,
/// its version 2.
List<KapyMessage> _twoVersions({String? more}) => [
  ..._board(),
  _question('q3', 'Add what I said about going early.'),
  _answer(
    'a3',
    'Added it under the plan:\n\n${_page(quoted: true, more: more)}',
  ),
];

/// Earlier questions above board 3's, so the chat scrolls.
List<KapyMessage> _longer() => [
  for (var i = 0; i < 6; i++) ...[
    _question('e$i', 'What did I note about day ${i + 1}?'),
    _answer(
      'f$i',
      'Day ${i + 1}: the walk along the river, lunch near the square, and '
          'the tram back before it gets dark. You wanted to keep the evening '
          'free for the concert.',
      at: DateTime(2027, 1, 9, 9, i),
    ),
  ],
  ..._twoVersions(),
];

KapyChat _chat(List<KapyMessage> messages) => KapyChat(
  id: 'c1',
  title: 'Sintra',
  createdAt: _now,
  updatedAt: _now,
  model: KapyModel.cloud,
  messages: messages,
);

final _recording = NoteVoiceRef(
  offset: 0,
  hash: 'r1',
  key: Uint8List(32),
  bytes: 1,
  durationMs: 42000,
  peaks: Uint8List.fromList([
    for (var i = 0; i < 48; i++) [40, 90, 160, 220, 120, 70, 180, 250][i % 8],
  ]),
);

FakeKapyAi _ai(List<KapyMessage> messages) =>
    FakeKapyAi(
        pro: true,
        usage: CloudUsage(
          remaining: 412,
          limit: 500,
          resetsAt: DateTime(2027, 2),
        ),
      )
      ..set(model: KapyModel.cloud, current: _chat(messages))
      ..retryable.add('a2')
      ..mediaFor = (handle) => handle == 'media/sintra/r1'
          ? AnswerNoteMedia(
              noteId: 'sintra',
              noteTitle: 'Sintra ideas',
              ref: _recording,
            )
          : null;

class _Backend implements VoicePlayerBackend {
  int plays = 0;
  final _positions = StreamController<Duration>.broadcast();
  final _completions = StreamController<void>.broadcast();

  @override
  Future<Duration?> load(File file) async => const Duration(seconds: 42);

  @override
  Future<void> play() async => plays++;

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> stop() async {}

  @override
  Stream<Duration> get positions => _positions.stream;

  @override
  Stream<void> get completions => _completions.stream;
  @override
  Stream<bool> get aloud => const Stream.empty();

  @override
  Future<void> dispose() async {}
}

/// The phone's screen, its status bar and its home bar, with the app's
/// platform the one Flutter's variant sets.
void _asPhone(WidgetTester tester) {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(
    top: _statusBar,
    bottom: _homeBar,
  );
  addTearDown(tester.view.reset);
}

/// What the page under Kapy AI's sheet saw happen, and the app's one
/// player.
class _Phone {
  _Phone(this.player, this.backend, this.controller);

  final VoicePlayer player;
  final _Backend backend;
  final KapyAiPanelController controller;
  final opened = <String>[];
  final voices = <(String, String)>[];
}

final _frame = GlobalKey();

/// Kapy AI's sheet over a note on a phone, as the home page puts it up:
/// resting over the note ([rest]) or at full height, its answers showing
/// the person's recordings through the app's one player.
Future<_Phone> _sheet(
  WidgetTester tester,
  FakeKapyAi ai, {
  bool rest = false,
  Brightness brightness = Brightness.light,
  bool noteOpen = true,
}) async {
  _asPhone(tester);
  final dir = Directory.systemTemp.createTempSync('kapy-ai-phone-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final backend = _Backend();
  final player = VoicePlayer(
    files: (hash) async => File('${dir.path}/$hash'),
    backend: backend,
  );
  addTearDown(player.dispose);
  final controller = KapyAiPanelController()..open(noteId: 'n1');
  addTearDown(controller.dispose);
  final dictation = DictationController(
    recorder: () => FakeMicrophone(),
    device: FakeTranscriber('device'),
    tempDirectory: dir,
  );
  addTearDown(dictation.dispose);
  final phone = _Phone(player, backend, controller);
  late BuildContext page;
  await tester.pumpWidget(
    RepaintBoundary(
      key: _frame,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        debugShowCheckedModeBanner: false,
        home: Builder(
          builder: (context) {
            page = context;
            return Scaffold(
              backgroundColor: context.palette.editorBackground,
              body: const SafeArea(child: Text('Trip budget')),
            );
          },
        ),
      ),
    ),
  );
  showKapyAiSheet(
    page,
    rest: rest,
    panel: (close, expand, compact) => KapyAnswerMediaScope(
      kapyAi: ai,
      store: BlobStore(directory: dir),
      player: player,
      onOpenVoice: (noteId, ref) async => phone.voices.add((noteId, ref.hash)),
      child: KapyAiPanel(
        kapyAi: ai,
        controller: controller,
        inSheet: true,
        compact: compact,
        onExpand: expand,
        noteOf: (id) => switch (id) {
          'n1' => (title: 'Trip budget', archived: false),
          'sintra' => (title: 'Sintra ideas', archived: false),
          _ => null,
        },
        onOpenNote: (id) {
          close();
          phone.opened.add(id);
        },
        onManageAccounts: () {},
        onClose: close,
        onAddToNote: noteOpen ? (_) => true : null,
        addToNoteTitle: 'Trip budget',
        now: () => _now,
        // Add and the mic, as the app gives them.
        mentionPlace: () => KapyMentionPlace(
          notes: const [],
          today: _now,
          notesOnDay: (_) => const [],
        ),
        dictation: dictation,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return phone;
}

Finder _key(String key) => find.byKey(ValueKey(key));

Finder get _card => _key('kapy-ai-draft-card-s4t1');
Finder get _draftScreen => _key('kapy-ai-draft-screen');
Finder get _sheetFinder => _key('kapy-ai-sheet');
Finder get _field => _key('kapy-ai-draft-field');
Finder get _fieldCard => _key('kapy-ai-draft-field-card');

ScrollPosition _chatScroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(KapyAiConversation),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

ScrollPosition _draftScroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: _key('kapy-ai-draft-scroll'),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

/// Scrolls [finder] to the middle of what shows it, clear of the chat's
/// Latest button.
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
}

/// Opens the latest version from its card, as a tap does.
Future<void> _openDraft(WidgetTester tester) async {
  await _reveal(tester, _card.last);
  await tester.tap(_card.last);
  await tester.pumpAndSettle();
}

Future<void> _keyboardUp(WidgetTester tester) async {
  tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
  await tester.pumpAndSettle();
}

Future<void> _keyboardDown(WidgetTester tester) async {
  tester.view.resetViewInsets();
  await tester.pumpAndSettle();
}

/// Lets a toast's timer run out.
Future<void> _toastGone(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 10));

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  group('a draft from its card', () {
    testWidgets(
      'opens over everything, as on the board, and Chat goes back '
      'to the same place in the chat',
      variant: _phones,
      (tester) async {
        await _sheet(tester, _ai(_longer()));
        await _reveal(tester, _card.last);
        final scroll = _chatScroll(tester);
        expect(scroll.maxScrollExtent, greaterThan(0));
        final place = scroll.pixels;
        final card = tester.getRect(_card.last);

        await tester.tap(_card.last);
        await tester.pumpAndSettle();
        expect(_draftScreen, findsOneWidget);
        expect(tester.getRect(_draftScreen), Offset.zero & _screen);
        expect(find.text('Chat'), findsOneWidget);
        expect(_key('kapy-ai-draft-copy'), findsOneWidget);
        expect(find.text('Save as a note'), findsOneWidget);
        expect(find.text('Sintra, Saturday'), findsOneWidget);
        expect(find.text('Version 2 of 2'), findsOneWidget);
        expect(
          tester.widget<TextField>(_field).decoration?.hintText,
          kapyAiHintOnDraft,
        );
        // Under the status bar, not behind it.
        expect(
          tester.getRect(_key('kapy-ai-draft-header')).top,
          greaterThanOrEqualTo(_statusBar),
        );
        // The sheet and its chat wait underneath, as they were.
        expect(_sheetFinder, findsNothing);
        expect(
          find.byKey(const ValueKey('kapy-ai-sheet'), skipOffstage: false),
          findsOneWidget,
        );

        await tester.tap(_key('kapy-ai-draft-back'));
        await tester.pumpAndSettle();
        expect(_draftScreen, findsNothing);
        expect(_sheetFinder, findsOneWidget);
        expect(_chatScroll(tester).pixels, place);
        expect(tester.getRect(_card.last), card);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'an earlier card opens the version it holds',
      variant: _phones,
      (tester) async {
        await _sheet(tester, _ai(_twoVersions()));
        await _reveal(tester, _card.first);
        await tester.tap(_card.first);
        await tester.pumpAndSettle();
        expect(find.text('Version 1 of 2'), findsOneWidget);
        expect(
          find.textContaining('tour buses', findRichText: true),
          findsNothing,
        );
      },
    );
  });

  group('the system’s back', () {
    testWidgets(
      'Android’s back closes the draft first, then the sheet as '
      'it does today',
      variant: _android,
      (tester) async {
        await _sheet(tester, _ai(_twoVersions()));
        await _openDraft(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_draftScreen, findsNothing);
        expect(_sheetFinder, findsOneWidget);
        expect(_card, findsWidgets);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_sheetFinder, findsNothing);
        expect(find.text('Trip budget'), findsOneWidget);
      },
    );

    testWidgets(
      'a swipe from the left edge goes back to the chat',
      variant: _iPhone,
      (tester) async {
        await _sheet(tester, _ai(_twoVersions()));
        await _openDraft(tester);
        final swipe = await tester.startGesture(const Offset(4, 420));
        await swipe.moveBy(const Offset(120, 0));
        await tester.pump();
        await swipe.moveBy(const Offset(200, 0));
        await tester.pump();
        await swipe.up();
        await tester.pumpAndSettle();
        expect(_draftScreen, findsNothing);
        expect(_sheetFinder, findsOneWidget);
      },
    );

    testWidgets(
      'while it is changed by hand, back leaves the change first',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions());
        await _sheet(tester, ai);
        await _openDraft(tester);
        await tester.tap(_key('kapy-ai-draft-edit'));
        await tester.pumpAndSettle();
        await tester.enterText(_key('kapy-ai-draft-edit-field'), 'Only Pena');
        await tester.pump();

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_draftScreen, findsOneWidget);
        expect(_key('kapy-ai-draft-edit-field'), findsNothing);
        expect(ai.calls.where((call) => call.startsWith('saveDraft')), isEmpty);
        expect(find.text('Version 2 of 2'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_draftScreen, findsNothing);
        expect(_sheetFinder, findsOneWidget);
      },
    );
  });

  group('the keyboard', () {
    testWidgets(
      'Ask to change this draft stays just above it, and the draft '
      'scrolls',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions(more: '\n$_quote\n\n$_quote'));
        await _sheet(tester, ai);
        await _openDraft(tester);
        // Down, the field sits clear of the home bar.
        expect(tester.getRect(_fieldCard).bottom, _screen.height - _homeBar);

        await tester.tap(_field);
        await _keyboardUp(tester);
        final keyboardTop = _screen.height - _keyboard;
        expect(tester.getRect(_fieldCard).bottom, keyboardTop - 8);
        expect(
          tester.getRect(_key('kapy-ai-draft-scroll')).bottom,
          lessThanOrEqualTo(tester.getRect(_fieldCard).top),
        );
        final scroll = _draftScroll(tester);
        expect(scroll.maxScrollExtent, greaterThan(0));
        await tester.drag(_key('kapy-ai-draft-scroll'), const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(scroll.pixels, scroll.maxScrollExtent);
        final last = find
            .textContaining('From your voice note', findRichText: true)
            .last;
        expect(
          tester.getRect(last).bottom,
          lessThanOrEqualTo(tester.getRect(_fieldCard).top),
        );

        await tester.enterText(_field, 'Shorter');
        await tester.pump();
        await tester.tap(_key('kapy-ai-draft-send'));
        await tester.pump();
        expect(ai.calls.last, 'askAboutDraft:c1:s4t1:Shorter:a3');

        await _keyboardDown(tester);
        expect(tester.getRect(_fieldCard).bottom, _screen.height - _homeBar);
      },
    );

    testWidgets(
      'a phone with buttons at its foot keeps the field above them',
      variant: _android,
      (tester) async {
        await _sheet(tester, _ai(_twoVersions()));
        tester.view.padding = const FakeViewPadding(
          top: _statusBar,
          bottom: 48,
        );
        await _openDraft(tester);
        expect(tester.getRect(_fieldCard).bottom, _screen.height - 48);
      },
    );
  });

  group('Save as a note', () {
    testWidgets(
      'New note and Add to the open note, each with Undo and its '
      'toast',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions());
        await _sheet(tester, ai);
        await _openDraft(tester);
        await tester.tap(_key('kapy-ai-draft-save'));
        await tester.pumpAndSettle();
        expect(find.text('New note'), findsOneWidget);
        expect(find.text('Add to “Trip budget”'), findsOneWidget);
        // Rows a finger can hit.
        expect(
          tester.getSize(_key('kapy-ai-draft-save-new')).height,
          greaterThanOrEqualTo(44),
        );

        await tester.tap(_key('kapy-ai-draft-save-new'));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'saveDraftAsNote:s4t1:a3');
        expect(find.text('Saved as a new note'), findsOneWidget);
        expect(find.text('Open'), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await tester.pump();
        expect(ai.draftUndos, 1);
        await _toastGone(tester);

        await tester.tap(_key('kapy-ai-draft-save'));
        await tester.pumpAndSettle();
        await tester.tap(_key('kapy-ai-draft-save-add'));
        await tester.pumpAndSettle();
        expect(ai.calls.last, 'addDraftToNote:s4t1:a3:n1');
        expect(find.text('Added to “Trip budget”'), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await tester.pump();
        expect(ai.draftUndos, 2);
        expect(_draftScreen, findsOneWidget);
        await _toastGone(tester);
      },
    );

    testWidgets('an Undo the note refuses says why', variant: _phones, (
      tester,
    ) async {
      final ai = _ai(_twoVersions())..draftUndoWorks = false;
      await _sheet(tester, ai);
      await _openDraft(tester);
      await tester.tap(_key('kapy-ai-draft-save'));
      await tester.pumpAndSettle();
      await tester.tap(_key('kapy-ai-draft-save-add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This can’t be undone here any more, because the note has changed '
          'since.',
        ),
        findsOneWidget,
      );
      await _toastGone(tester);
    });

    testWidgets(
      'a draft that can’t be kept says why, and stays',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions())
          ..draftKept = (
            noteId: null,
            refused: 'This draft is too long for a note.',
          );
        await _sheet(tester, ai);
        await _openDraft(tester);
        await tester.tap(_key('kapy-ai-draft-save'));
        await tester.pumpAndSettle();
        await tester.tap(_key('kapy-ai-draft-save-new'));
        await tester.pumpAndSettle();
        expect(find.text('This draft is too long for a note.'), findsOneWidget);
        expect(_draftScreen, findsOneWidget);
        await _toastGone(tester);
      },
    );

    testWidgets(
      'with no note open it offers New note alone',
      variant: _phones,
      (tester) async {
        await _sheet(tester, _ai(_twoVersions()), noteOpen: false);
        await _openDraft(tester);
        await tester.tap(_key('kapy-ai-draft-save'));
        await tester.pumpAndSettle();
        expect(_key('kapy-ai-draft-save-new'), findsOneWidget);
        expect(_key('kapy-ai-draft-save-add'), findsNothing);
      },
    );

    testWidgets(
      'Open in the toast, after the draft has gone back, opens the '
      'note and nothing else',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions());
        final phone = await _sheet(tester, ai);
        await _openDraft(tester);
        await tester.tap(_key('kapy-ai-draft-save'));
        await tester.pumpAndSettle();
        await tester.tap(_key('kapy-ai-draft-save-new'));
        await tester.pumpAndSettle();
        await tester.tap(_key('kapy-ai-draft-back'));
        await tester.pumpAndSettle();
        expect(_sheetFinder, findsOneWidget);

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(phone.opened, ['kept']);
        expect(_sheetFinder, findsNothing);
        // The page under the sheet stays.
        expect(find.text('Trip budget'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _toastGone(tester);
      },
    );
  });

  group('changed by hand', () {
    testWidgets('Cancel and Save, with the keyboard up', variant: _phones, (
      tester,
    ) async {
      final ai = _ai(_twoVersions());
      await _sheet(tester, ai);
      await _openDraft(tester);
      await tester.tap(_key('kapy-ai-draft-edit'));
      await _keyboardUp(tester);
      final edit = _key('kapy-ai-draft-edit-field');
      expect(edit, findsOneWidget);
      // No field asking for a change while the person makes one.
      expect(_field, findsNothing);
      final header = tester.getRect(_key('kapy-ai-draft-header'));
      expect(header.top, greaterThanOrEqualTo(_statusBar));
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      // The draft ends at the keyboard, and scrolls under the header.
      expect(
        tester.getRect(_key('kapy-ai-draft-scroll')).bottom,
        _screen.height - _keyboard,
      );

      await tester.enterText(edit, 'Train at 9:11\nPena first');
      await tester.pump();
      await tester.tap(_key('kapy-ai-draft-edit-cancel'));
      await tester.pumpAndSettle();
      expect(edit, findsNothing);
      expect(_field, findsOneWidget);
      expect(ai.calls.where((call) => call.startsWith('saveDraft')), isEmpty);

      await tester.tap(_key('kapy-ai-draft-edit'));
      await tester.pumpAndSettle();
      await tester.enterText(edit, '- [ ] Train at 9:11\n- [ ] Pena first');
      await tester.pump();
      await tester.tap(_key('kapy-ai-draft-edit-save'));
      await tester.pumpAndSettle();
      expect(
        ai.calls.last,
        'saveDraftEdit:c1:s4t1:- [ ] Train at 9:11\n- [ ] Pena first',
      );
      expect(edit, findsNothing);
      expect(find.text('Version 3 of 3'), findsOneWidget);
      expect(find.textContaining('Pena first', findRichText: true), findsOne);
      await _keyboardDown(tester);

      await tester.tap(_key('kapy-ai-draft-back'));
      await tester.pumpAndSettle();
      expect(find.text('You changed Sintra, Saturday · version 3'), findsOne);
    });

    testWidgets(
      'with the keyboard down, a change by hand ends above the '
      'home bar',
      variant: _iPhone,
      (tester) async {
        await _sheet(tester, _ai(_twoVersions()));
        await _openDraft(tester);
        await tester.tap(_key('kapy-ai-draft-edit'));
        await _keyboardDown(tester);
        final scroll = tester.widget<SingleChildScrollView>(
          _key('kapy-ai-draft-scroll'),
        );
        expect(scroll.padding!.vertical, 14 + 24 + _homeBar);
      },
    );
  });

  group('a recording in an answer', () {
    testWidgets(
      'plays in the app’s one player, and a tap opens its summary '
      'and transcript',
      variant: _phones,
      (tester) async {
        final phone = await _sheet(tester, _ai(_twoVersions()));
        final recording = _key('kapy-ai-recording-r1');
        await _reveal(tester, recording);
        expect(find.byType(NoteVoiceChip), findsOneWidget);
        expect(find.text('In Sintra ideas'), findsOneWidget);

        await tester.tap(
          find.descendant(of: recording, matching: find.byType(InkWell)).first,
        );
        await tester.pumpAndSettle();
        expect(phone.player.activeHash, 'r1');
        expect(phone.player.isPlaying('r1'), isTrue);
        expect(phone.backend.plays, 1);

        final card = tester.getRect(_key('voice-chip-card'));
        await tester.tapAt(card.centerRight - const Offset(24, 0));
        await tester.pumpAndSettle();
        expect(phone.voices, [('sintra', 'r1')]);
      },
    );
  });

  group('asked from the draft', () {
    testWidgets(
      'the version asked for streams in on the draft, and shows '
      'once written',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions());
        await _sheet(tester, ai);
        await _openDraft(tester);
        await tester.enterText(_field, 'Add an umbrella');
        await tester.pump();
        await tester.tap(_key('kapy-ai-draft-send'));
        final asked = [..._twoVersions(), _question('q4', 'Add an umbrella')];
        ai.set(current: _chat(asked));
        await tester.pump();
        ai
          ..writing = (
            chatId: 'c1',
            text:
                'Added.\n\n:::page Sintra, Saturday\n- [ ] ${_todos.first}\n'
                '- [ ] Umbrella\n',
          )
          ..set(answering: true);
        await tester.pump();
        expect(_draftScreen, findsOneWidget);
        expect(find.text('Version 3 of 3'), findsOneWidget);
        expect(find.text('Writing the draft · 2 lines so far'), findsOneWidget);

        ai
          ..writing = null
          ..set(
            answering: false,
            current: _chat([
              ...asked,
              _answer('a4', 'Added.\n\n${_page(more: '- [ ] Umbrella')}'),
            ]),
          );
        await tester.pumpAndSettle();
        expect(_draftScreen, findsOneWidget);
        expect(find.text('Version 3 of 3'), findsOneWidget);
        expect(find.textContaining('Umbrella', findRichText: true), findsOne);
      },
    );
  });

  group('larger text', () {
    for (final width in [390.0, 360.0]) {
      testWidgets(
        'the draft’s header keeps to one row at twice the text, '
        '${width.toInt()} wide',
        variant: _phones,
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await _sheet(tester, _ai(_twoVersions()));
          tester.view.physicalSize = Size(width, _screen.height);
          await tester.pumpAndSettle();
          await _openDraft(tester);
          expect(tester.takeException(), isNull);
          expect(find.text('Save as a note'), findsOneWidget);
          expect(
            tester.getRect(_key('kapy-ai-draft-save')).right,
            lessThanOrEqualTo(width),
          );
          await tester.tap(_key('kapy-ai-draft-edit'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('the sheet at its compact rest', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'the draft card and the recording fit, at ${scale}x text',
        variant: _phones,
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await _sheet(tester, _ai(_board()), rest: true);
          final sheet = tester.getRect(_sheetFinder);
          expect(sheet.top, greaterThan(_screen.height * 0.3));
          await _reveal(tester, _card);
          final card = tester.getRect(_card);
          expect(card.left, greaterThanOrEqualTo(sheet.left));
          expect(card.right, lessThanOrEqualTo(sheet.right));
          expect(
            card.height,
            scale == 1 ? KapyDraftCard.touchHeight : greaterThan(62),
          );
          // Its two lines sit inside it.
          for (final line in [
            'kapy-ai-draft-card-title',
            'kapy-ai-draft-card-line',
          ]) {
            final rect = tester.getRect(_key(line));
            expect(rect.top, greaterThanOrEqualTo(card.top));
            expect(rect.bottom, lessThanOrEqualTo(card.bottom));
          }
          await _reveal(tester, _key('kapy-ai-recording-r1'));
          final recording = tester.getRect(_key('kapy-ai-recording-r1'));
          expect(recording.right, lessThanOrEqualTo(sheet.right));
          expect(tester.takeException(), isNull);

          await _reveal(tester, _card);
          await tester.tap(_card);
          await tester.pumpAndSettle();
          expect(_draftScreen, findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'a draft being written holds its card’s height, at '
        '${scale}x text',
        variant: _phones,
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final ai = _ai(_board().take(3).toList())..set(answering: true);
          await _sheet(tester, ai, rest: true);
          Future<void> stream(String text) async {
            ai.writing = (chatId: 'c1', text: text);
            ai.set();
            for (var i = 0; i < 80; i++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
          }

          const lead = 'Here’s Saturday, with Pena first:';
          await stream(
            '$lead\n\n:::page Sintra, Saturday\n- [ ] ${_todos.first}\n',
          );
          final writing = _key('kapy-ai-draft-writing');
          expect(writing, findsOneWidget);
          final height = tester.getSize(writing).height;
          final words = tester.getTopLeft(find.text(lead));
          await stream(
            '$lead\n\n:::page Sintra, Saturday\n'
            '${[for (final todo in _todos) '- [ ] $todo'].join('\n')}\n',
          );
          expect(
            find.text('Writing the draft · 6 lines so far'),
            findsOneWidget,
          );
          expect(tester.getSize(writing).height, height);
          expect(tester.getTopLeft(find.text(lead)), words);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Hidden Notes', () {
    testWidgets(
      'while locked, nothing from a hidden note shows on the phone',
      variant: _phones,
      (tester) async {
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
        var open = false;
        // The engine finds no recording of a hidden note while Hidden Notes is
        // locked, so it stays its words; a link to one is its words too.
        final ai = _ai([
          ..._board(recording: 'media/diary/r9'),
          _question('q3', 'Add what the diary says.'),
          _answer(
            'a3',
            'Added:\n\n'
                '${_page(more: '\nAs in [the diary](kapy:note/diary).')}',
          ),
        ])..linkedNoteOf = (id) => id == 'diary' && open ? 'Diary' : null;
        await _sheet(tester, ai);
        expect(find.byType(NoteVoiceChip), findsNothing);
        await _openDraft(tester);
        expect(
          find.textContaining('As in the diary.', findRichText: true),
          findsOneWidget,
        );
        expect(find.textContaining('Diary', findRichText: true), findsNothing);
        await tester.tap(_key('kapy-ai-draft-copy'));
        await tester.pump();
        expect(copied.last, contains('As in the diary.'));
        expect(copied.last, isNot(contains('Diary')));
        expect(copied.last, isNot(contains('kapy:')));
        await _toastGone(tester);

        // Opened, the link names it; locked again while the draft is open, its
        // name goes at once.
        open = true;
        ai.set();
        await tester.pump();
        expect(
          find.textContaining('As in Diary.', findRichText: true),
          findsOne,
        );
        open = false;
        ai.set();
        await tester.pump();
        expect(find.textContaining('Diary', findRichText: true), findsNothing);
      },
    );
  });

  group('when it goes wrong', () {
    testWidgets(
      'a draft no longer in the chat closes, and the menu over it',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions());
        await _sheet(tester, ai);
        await _openDraft(tester);
        await tester.tap(_key('kapy-ai-draft-save'));
        await tester.pumpAndSettle();
        expect(find.text('New note'), findsOneWidget);

        ai.set(current: _chat(_board().take(1).toList()));
        await tester.pumpAndSettle();
        expect(_draftScreen, findsNothing);
        expect(find.text('New note'), findsNothing);
        expect(_sheetFinder, findsOneWidget);
        expect(_card, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a notice that holds a change up goes back to the chat, '
      'where it shows',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions());
        await _sheet(tester, ai);
        await _openDraft(tester);
        await tester.enterText(_field, 'Add an umbrella');
        await tester.pump();
        await tester.tap(_key('kapy-ai-draft-send'));
        await tester.pump();
        expect(ai.calls.last, 'askAboutDraft:c1:s4t1:Add an umbrella:a3');
        // As the app does: the question shows in the chat first, and then
        // the notice holds its answer up.
        ai.set(
          current: _chat([
            ..._twoVersions(),
            _question('q4', 'Add an umbrella'),
          ]),
        );
        await tester.pump();
        expect(_draftScreen, findsOneWidget);
        ai.set(pending: const KapyCloudConsent());
        await tester.pumpAndSettle();
        expect(_draftScreen, findsNothing);
        expect(_sheetFinder, findsOneWidget);
      },
    );

    testWidgets(
      'no asking while an answer is still written',
      variant: _phones,
      (tester) async {
        final ai = _ai(_twoVersions());
        await _sheet(tester, ai);
        await _openDraft(tester);
        ai.set(answering: true);
        await tester.enterText(_field, 'Shorter');
        await tester.pump();
        await tester.tap(_key('kapy-ai-draft-send'));
        await tester.pump();
        expect(
          ai.calls.where((call) => call.startsWith('askAboutDraft')),
          isEmpty,
        );
      },
    );
  });

  group('goldens', () {
    for (final brightness in Brightness.values) {
      final name = brightness.name;
      testWidgets('board 3: the chat, $name', variant: _iPhone, (tester) async {
        await _sheet(tester, _ai(_board()), brightness: brightness);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await expectLater(
          find.byKey(_frame),
          matchesGoldenFile('goldens/kapy_ai_phone_chat_$name.png'),
        );
      });

      testWidgets('board 4: the draft, $name', variant: _iPhone, (
        tester,
      ) async {
        await _sheet(tester, _ai(_twoVersions()), brightness: brightness);
        await _openDraft(tester);
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await expectLater(
          find.byKey(_frame),
          matchesGoldenFile('goldens/kapy_ai_phone_draft_$name.png'),
        );
      });

      testWidgets('a post, $name', variant: _iPhone, (tester) async {
        final ai =
            _ai([
                _question('q1', 'Make a post from my day.'),
                _answer(
                  'a1',
                  ':::page Post for LinkedIn {#p1 post=linkedin}\n'
                      'Sent the deck to Arjun this morning. Ran 5k after work, '
                      'first run in a while. Big week for the whole team.\n:::',
                ),
              ])
              ..postNotesText = {
                'p1':
                    'My day\nSent the deck to Arjun this morning. Ran 5k after '
                    'work, first run in a while.',
              };
        await _sheet(tester, ai, brightness: brightness);
        await _reveal(tester, _key('kapy-ai-draft-card-p1').last);
        await tester.tap(_key('kapy-ai-draft-card-p1').last);
        await tester.pumpAndSettle();
        await loadPostMarks(tester, find.byKey(_frame));
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.text('Share'), findsOneWidget);
        await expectLater(
          find.byKey(_frame),
          matchesGoldenFile('goldens/kapy_ai_phone_post_$name.png'),
        );
      });
    }
  });
}
