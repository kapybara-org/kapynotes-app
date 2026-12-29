import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_draft.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// Drafts beside the chat (KAP-1068): the card in the chat, fixed while it
/// streams; the draft in the chat's place in the panel and over everything
/// on a phone; its versions, the person's own changes, a change asked
/// for, Save as a note with Undo, Esc, and Hidden Notes.

final _now = DateTime(2026, 11, 17, 12);

const _items = [
  'Light jacket for the evenings by the river',
  'Walking shoes for the hills of Sintra',
  'Adapter for the plugs, type F',
  'Printed hotel confirmation and the booking code',
  'Viva Viagem card for the trams and the metro',
  'Sun cream, the small travel size',
  'A book for the train to Sintra and back',
  'Swimsuit, in case the hotel pool is open',
];

String _body([List<String> items = _items]) => [
  '### Clothes',
  for (final item in items) '- [ ] $item',
  '',
  '| Bag | Weight |',
  '| :--- | ---: |',
  '| Carry-on | 7 kg |',
  '| Checked | 18 kg |',
].join('\n');

String _page(String body, {String id = 'k7f2', bool edited = false}) =>
    ':::page Packing list for Lisbon {#$id${edited ? ' edited' : ''}}\n'
    '$body\n:::';

String _answerText([String? body]) =>
    'Here is a list built around your trip.\n\n${_page(body ?? _body())}\n\n'
    'Tell me if you want it shorter.';

KapyMessage _question(String id, String text) =>
    KapyMessage(id: id, role: KapyRole.user, text: text, at: _now);

KapyMessage _answer(String id, String text) => KapyMessage(
  id: id,
  role: KapyRole.assistant,
  text: text,
  at: DateTime(2026, 11, 17, 10, 14),
  model: KapyModel.cloud,
);

KapyChat _chat(List<KapyMessage> messages) => KapyChat(
  id: 'c1',
  title: 'Lisbon trip',
  createdAt: _now,
  updatedAt: _now,
  model: KapyModel.cloud,
  messages: messages,
);

List<KapyMessage> get _oneVersion => [
  _question('q1', 'Make me a packing list for Lisbon'),
  _answer('a1', _answerText()),
];

List<KapyMessage> get _twoVersions => [
  ..._oneVersion,
  _question('q2', 'Shorter'),
  _answer('a2', 'Shorter:\n\n${_page(_body(_items.take(6).toList()))}'),
];

/// A draft part way through being written, as the chat's card has it.
AnswerPage _writingPage() => answerBlocks(
  ':::page Packing list for Lisbon\n### Clothes\n'
  '${[for (final item in _items) '- [ ] $item'].join('\n')}\n',
  streaming: true,
).whereType<AnswerPage>().first;

FakeKapyAi _ai(List<KapyMessage> messages) => FakeKapyAi(
  pro: true,
  usage: CloudUsage(remaining: 412, limit: 500, resetsAt: DateTime(2026, 12)),
)..set(model: KapyModel.cloud, current: _chat(messages));

KapyAiPanelController _controller() {
  final controller = KapyAiPanelController()..open(noteId: 'n1');
  addTearDown(controller.dispose);
  return controller;
}

Widget _panel(
  FakeKapyAi ai,
  KapyAiPanelController controller, {
  bool inSheet = false,
  bool noteOpen = true,
  VoidCallback? onClose,
  ValueChanged<String>? onOpenNote,
}) => KapyAiPanel(
  kapyAi: ai,
  controller: controller,
  inSheet: inSheet,
  noteOf: (id) => switch (id) {
    'n1' => (title: 'Trip budget', archived: false),
    _ => null,
  },
  onOpenNote: onOpenNote ?? (_) {},
  onManageAccounts: () {},
  onClose: onClose ?? controller.close,
  onAddToNote: noteOpen ? (_) => true : null,
  addToNoteTitle: 'Trip budget',
  now: () => _now,
);

Widget _app(
  Widget child, {
  Brightness brightness = Brightness.light,
  double width = 360,
}) => MaterialApp(
  theme: brightness == Brightness.dark ? KapyTheme.dark() : KapyTheme.light(),
  debugShowCheckedModeBanner: false,
  home: Scaffold(
    body: Center(
      child: SizedBox(width: width, height: 760, child: child),
    ),
  ),
);

Finder _key(String key) => find.byKey(ValueKey(key));

Finder get _card => _key('kapy-ai-draft-card-k7f2');
Finder get _draft => _key('kapy-ai-draft');

String? _hint(WidgetTester tester) =>
    tester.widget<TextField>(_key('kapy-ai-field')).decoration?.hintText;

/// The clipboard's text as the draft's Copy left it.
String? Function() _clipboard(WidgetTester tester) {
  String? copied;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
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
  return () => copied;
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(_card);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  group('in the chat', () {
    testWidgets('an answer with a draft shows its card, not its lines', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_panel(_ai(_oneVersion), _controller())));
      expect(_card, findsOneWidget);
      expect(find.text('Packing list for Lisbon'), findsOneWidget);
      expect(find.text('Draft · 8 to-dos and a table'), findsOneWidget);
      expect(find.text('Here is a list built around your trip.'), findsOne);
      expect(find.text('Tell me if you want it shorter.'), findsOneWidget);
      expect(find.textContaining('Light jacket'), findsNothing);
      expect(find.textContaining(':::'), findsNothing);
      expect(tester.getSize(_card).height, KapyDraftCard.height);
    });

    testWidgets('a draft the app never kept draws what it holds, as before', (
      tester,
    ) async {
      final bare = 'Here it is.\n\n:::page Packing list\n${_body()}\n:::';
      await tester.pumpWidget(
        _app(
          _panel(
            _ai([_question('q1', 'List?'), _answer('a1', bare)]),
            _controller(),
          ),
        ),
      );
      expect(_key('kapy-ai-draft-card-null'), findsNothing);
      expect(
        find.textContaining('Light jacket', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('while it streams, the card keeps one height and the words '
        'before it stay put', (tester) async {
      final ai = _ai([_question('q1', 'Make me a packing list for Lisbon')])
        ..set(answering: true);
      Future<void> stream(String text) async {
        ai.writing = (chatId: 'c1', text: text);
        ai.set();
        for (var i = 0; i < 80; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      await tester.pumpWidget(_app(_panel(ai, _controller())));
      const lead = 'Here is a list built around your trip.';
      await stream('$lead\n\n:::page Packing list for Lisbon\n### Clothes\n');
      final writing = _key('kapy-ai-draft-writing');
      expect(writing, findsOneWidget);
      expect(find.text('Writing the draft · 1 line so far'), findsOneWidget);
      final height = tester.getSize(writing).height;
      final words = tester.getTopLeft(find.text(lead));
      expect(height, KapyDraftCard.height);

      await stream(
        '$lead\n\n:::page Packing list for Lisbon\n### Clothes\n'
        '${[for (final item in _items) '- [ ] $item'].join('\n')}\n',
      );
      expect(find.text('Writing the draft · 9 lines so far'), findsOneWidget);
      expect(tester.getSize(writing).height, height);
      expect(tester.getTopLeft(find.text(lead)), words);
      expect(find.textContaining('Light jacket'), findsNothing);
    });
  });

  group('open in the panel', () {
    testWidgets('opens in the chat’s place and Chat goes back', (tester) async {
      final controller = _controller();
      await tester.pumpWidget(_app(_panel(_ai(_oneVersion), controller)));
      expect(_hint(tester), kapyAiHintBesideNote);

      await _open(tester);
      expect(_draft, findsOneWidget);
      expect(_key('kapy-ai-draft-title'), findsOneWidget);
      expect(
        find.text(
          'Draft · changed ${clockTime(DateTime(2026, 11, 17, 10, 14))}',
        ),
        findsOneWidget,
      );
      expect(find.text('Version 1 of 1'), findsOneWidget);
      expect(
        find.textContaining('Light jacket', findRichText: true),
        findsOneWidget,
      );
      expect(_card, findsNothing);
      expect(controller.shownDraft('c1'), 'k7f2');
      expect(_hint(tester), kapyAiHintBesideDraft);

      await tester.tap(_key('kapy-ai-draft-back'));
      await tester.pumpAndSettle();
      expect(_draft, findsNothing);
      expect(_card, findsOneWidget);
      expect(controller.shownDraft('c1'), isNull);
      expect(_hint(tester), kapyAiHintBesideNote);
    });

    testWidgets('another chat on screen leaves its draft behind', (
      tester,
    ) async {
      final ai = _ai(_oneVersion);
      final controller = _controller();
      await tester.pumpWidget(_app(_panel(ai, controller)));
      await _open(tester);
      ai.set(
        current: KapyChat(
          id: 'c2',
          title: 'Other',
          createdAt: _now,
          updatedAt: _now,
          model: KapyModel.cloud,
          messages: [_question('x', 'Hello'), _answer('y', 'Hi.')],
        ),
      );
      await tester.pumpAndSettle();
      expect(_draft, findsNothing);
      expect(find.text('Hi.'), findsOneWidget);
    });

    testWidgets('a draft no longer in the chat closes', (tester) async {
      final ai = _ai(_oneVersion);
      final controller = _controller();
      await tester.pumpWidget(_app(_panel(ai, controller)));
      await _open(tester);
      ai.set(current: _chat([_question('q1', 'Make me a packing list')]));
      await tester.pumpAndSettle();
      expect(_draft, findsNothing);
      expect(controller.shownDraft('c1'), isNull);
    });

    testWidgets('‹ › step through its versions, the latest first', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_panel(_ai(_twoVersions), _controller())));
      // The first answer's card opens the version it holds.
      await tester.tap(_key('kapy-ai-draft-card-k7f2').last);
      await tester.pumpAndSettle();
      expect(find.text('Version 2 of 2'), findsOneWidget);
      expect(find.textContaining('Swimsuit', findRichText: true), findsNothing);
      final next = _key('kapy-ai-draft-version-next');
      expect(tester.widget<KapyAiIconButton>(next).onPressed, isNull);

      await tester.tap(_key('kapy-ai-draft-version-back'));
      await tester.pumpAndSettle();
      expect(find.text('Version 1 of 2'), findsOneWidget);
      expect(
        find.textContaining('Swimsuit', findRichText: true),
        findsOneWidget,
      );
      expect(
        tester
            .widget<KapyAiIconButton>(_key('kapy-ai-draft-version-back'))
            .onPressed,
        isNull,
      );

      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('Version 2 of 2'), findsOneWidget);
    });

    testWidgets('a card opens at the version its answer holds', (tester) async {
      await tester.pumpWidget(_app(_panel(_ai(_twoVersions), _controller())));
      await tester.tap(_card.first);
      await tester.pumpAndSettle();
      expect(find.text('Version 1 of 2'), findsOneWidget);
    });

    testWidgets('changed by hand: a new version, and one line in the chat', (
      tester,
    ) async {
      final ai = _ai(_oneVersion);
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await _open(tester);
      await tester.tap(_key('kapy-ai-draft-edit'));
      await tester.pumpAndSettle();
      final field = _key('kapy-ai-draft-edit-field');
      expect(tester.widget<TextField>(field).controller!.text, _body());
      final save = _key('kapy-ai-draft-edit-save');
      // Nothing changed yet, nothing to save.
      expect(tester.widget<KapyAiButton>(save).onPressed, isNull);

      await tester.enterText(field, '${_body()}\n- [ ] Umbrella');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(ai.calls.last, 'saveDraftEdit:c1:k7f2:${_body()}\n- [ ] Umbrella');
      expect(field, findsNothing);
      expect(find.text('Version 2 of 2'), findsOneWidget);
      expect(
        find.textContaining('Umbrella', findRichText: true),
        findsOneWidget,
      );
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);

      await tester.tap(_key('kapy-ai-draft-back'));
      await tester.pumpAndSettle();
      expect(
        find.text('You changed Packing list for Lisbon · version 2'),
        findsOneWidget,
      );
      expect(find.textContaining('by hand'), findsNothing);
      // The line opens the version it made.
      await tester.tap(
        find.text('You changed Packing list for Lisbon · version 2'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Version 2 of 2'), findsOneWidget);
    });

    testWidgets('Cancel and Esc leave a change by hand unsaved', (
      tester,
    ) async {
      final ai = _ai(_oneVersion);
      final controller = _controller();
      await tester.pumpWidget(_app(_panel(ai, controller)));
      await _open(tester);
      final field = _key('kapy-ai-draft-edit-field');

      await tester.tap(_key('kapy-ai-draft-edit'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Something else');
      await tester.tap(_key('kapy-ai-draft-edit-cancel'));
      await tester.pumpAndSettle();
      expect(field, findsNothing);

      await tester.tap(_key('kapy-ai-draft-edit'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Something else');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      // Esc left the change and nothing else: the draft is still open.
      expect(_draft, findsOneWidget);
      expect(ai.calls.where((call) => call.startsWith('saveDraft')), isEmpty);
      expect(find.text('Version 1 of 1'), findsOneWidget);
    });

    testWidgets('no change by hand while an answer is written', (tester) async {
      final ai = _ai(_oneVersion);
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await _open(tester);
      ai.set(answering: true);
      await tester.pump();
      expect(
        tester.widget<KapyAiIconButton>(_key('kapy-ai-draft-edit')).onPressed,
        isNull,
      );
    });

    testWidgets('a question asked beside it changes the draft', (tester) async {
      final ai = _ai(_oneVersion);
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await _open(tester);
      await tester.enterText(_key('kapy-ai-field'), 'Add an umbrella');
      await tester.pump();
      await tester.tap(_key('kapy-ai-send'));
      await tester.pump();
      expect(ai.calls.last, 'askAboutDraft:c1:k7f2:Add an umbrella');
      expect(ai.calls.where((call) => call.startsWith('ask:')), isEmpty);
    });

    testWidgets('the version asked for streams in beside the chat', (
      tester,
    ) async {
      final ai = _ai(_oneVersion);
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await _open(tester);
      await tester.enterText(_key('kapy-ai-field'), 'Add an umbrella');
      await tester.pump();
      await tester.tap(_key('kapy-ai-send'));
      ai
        ..set(
          answering: true,
          current: _chat([..._oneVersion, _question('q2', 'Add an umbrella')]),
        )
        ..writing = (
          chatId: 'c1',
          text:
              'Added.\n\n:::page Packing list for Lisbon\n### Clothes\n'
              '- [ ] Umbrella\n',
        );
      ai.set();
      await tester.pump();
      expect(_draft, findsOneWidget);
      expect(find.text('Version 2 of 2'), findsOneWidget);
      expect(find.text('Writing the draft · 2 lines so far'), findsOneWidget);
      expect(
        tester.widget<KapyAiIconButton>(_key('kapy-ai-draft-copy')).onPressed,
        isNull,
      );
    });

    testWidgets('a notice that holds the change up shows in the chat', (
      tester,
    ) async {
      final ai = _ai(_oneVersion);
      final controller = _controller();
      await tester.pumpWidget(_app(_panel(ai, controller)));
      await _open(tester);
      await tester.enterText(_key('kapy-ai-field'), 'Add an umbrella');
      await tester.pump();
      await tester.tap(_key('kapy-ai-send'));
      ai.set(pending: const KapyCloudConsent());
      await tester.pumpAndSettle();
      expect(_draft, findsNothing);
      expect(controller.shownDraft('c1'), isNull);
    });

    testWidgets('Esc: picker, then stop, then the draft, then the panel', (
      tester,
    ) async {
      final ai = _ai(_oneVersion);
      final controller = _controller();
      var closed = 0;
      await tester.pumpWidget(
        _app(_panel(ai, controller, onClose: () => closed++)),
      );
      await _open(tester);
      await tester.tap(_key('kapy-ai-model-button'));
      await tester.pump();
      expect(_key('kapy-ai-picker'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_key('kapy-ai-picker'), findsNothing);
      expect(_draft, findsOneWidget);

      ai.set(answering: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(ai.calls, contains('stopAnswer'));
      expect(_draft, findsOneWidget);

      ai.set(answering: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_draft, findsNothing);
      expect(closed, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(closed, 1);
    });

    testWidgets('Copy copies the version on screen, as words', (tester) async {
      final copied = _clipboard(tester);
      await tester.pumpWidget(_app(_panel(_ai(_twoVersions), _controller())));
      await tester.tap(_card.last);
      await tester.pumpAndSettle();
      await tester.tap(_key('kapy-ai-draft-version-back'));
      await tester.pumpAndSettle();
      await tester.tap(_key('kapy-ai-draft-copy'));
      await tester.pump();
      expect(copied(), _body());
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('Save as a note', () {
    Future<FakeKapyAi> openSave(
      WidgetTester tester, {
      bool noteOpen = true,
    }) async {
      final ai = _ai(_oneVersion);
      await tester.pumpWidget(
        _app(_panel(ai, _controller(), noteOpen: noteOpen)),
      );
      await _open(tester);
      await tester.tap(_key('kapy-ai-draft-save'));
      await tester.pumpAndSettle();
      return ai;
    }

    testWidgets('New note keeps the version, Open opens it and Undo takes '
        'it back', (tester) async {
      String? opened;
      final ai = _ai(_oneVersion);
      await tester.pumpWidget(
        _app(_panel(ai, _controller(), onOpenNote: (id) => opened = id)),
      );
      await _open(tester);
      await tester.tap(_key('kapy-ai-draft-save'));
      await tester.pumpAndSettle();
      expect(find.text('New note'), findsOneWidget);
      expect(find.text('Add to “Trip budget”'), findsOneWidget);

      await tester.tap(_key('kapy-ai-draft-save-new'));
      await tester.pumpAndSettle();
      expect(ai.calls.last, 'saveDraftAsNote:k7f2:a1');
      expect(find.text('Saved as a new note'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(ai.draftUndos, 1);
      await tester.pump(const Duration(seconds: 9));

      await tester.tap(_key('kapy-ai-draft-save'));
      await tester.pumpAndSettle();
      await tester.tap(_key('kapy-ai-draft-save-new'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(opened, 'kept');
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('Add to puts it in the note open beside, with Undo', (
      tester,
    ) async {
      final ai = await openSave(tester);
      await tester.tap(_key('kapy-ai-draft-save-add'));
      await tester.pumpAndSettle();
      expect(ai.calls.last, 'addDraftToNote:k7f2:a1:n1');
      expect(find.text('Added to “Trip budget”'), findsOneWidget);

      ai.draftUndoWorks = false;
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(ai.draftUndos, 1);
      expect(
        find.text(
          'This can’t be undone here any more, because the note has changed '
          'since.',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('with no note open it offers New note alone', (tester) async {
      await openSave(tester, noteOpen: false);
      expect(_key('kapy-ai-draft-save-new'), findsOneWidget);
      expect(_key('kapy-ai-draft-save-add'), findsNothing);
    });

    testWidgets('says why when it can’t', (tester) async {
      final ai = await openSave(tester);
      ai.draftKept = (
        noteId: null,
        refused: 'This draft is too long for a note.',
      );
      await tester.tap(_key('kapy-ai-draft-save-new'));
      await tester.pumpAndSettle();
      expect(find.text('This draft is too long for a note.'), findsOneWidget);
      expect(find.text('Saved as a new note'), findsNothing);
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('waits where there are no notes to keep it in', (tester) async {
      final ai = _ai(_oneVersion)..keepsDrafts = false;
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await _open(tester);
      await tester.tap(_key('kapy-ai-draft-save'));
      await tester.pumpAndSettle();
      expect(_key('kapy-ai-draft-save-new'), findsNothing);
    });
  });

  group('Hidden Notes', () {
    testWidgets('while locked, a link to a hidden note is its words, and '
        'Copy carries only those', (tester) async {
      final copied = _clipboard(tester);
      var open = true;
      final ai = _ai([
        _question('q1', 'Plans?'),
        _answer(
          'a1',
          _answerText('${_body()}\n\nAs in [the notebook](kapy:note/diary).'),
        ),
      ])..linkedNoteOf = (id) => id == 'diary' && open ? 'Diary' : null;
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await _open(tester);
      expect(
        find.textContaining('As in Diary.', findRichText: true),
        findsOneWidget,
      );

      open = false;
      ai.set();
      await tester.pump();
      expect(find.textContaining('Diary', findRichText: true), findsNothing);
      expect(
        find.textContaining('As in the notebook.', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(_key('kapy-ai-draft-copy'));
      await tester.pump();
      expect(copied(), contains('As in the notebook.'));
      expect(copied(), isNot(contains('Diary')));
      expect(copied(), isNot(contains('kapy:')));
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('on a phone', () {
    testWidgets(
      'a draft opens over everything, asks to change it, and '
      'Chat goes back',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final ai = _ai(_oneVersion);
        final controller = _controller();
        await tester.pumpWidget(
          _app(_panel(ai, controller, inSheet: true), width: 390),
        );
        expect(tester.getSize(_card).height, KapyDraftCard.touchHeight);
        await _open(tester);
        expect(_key('kapy-ai-draft-screen'), findsOneWidget);
        expect(find.text('Version 1 of 1'), findsOneWidget);
        final field = _key('kapy-ai-draft-field');
        expect(
          tester.widget<TextField>(field).decoration?.hintText,
          kapyAiHintOnDraft,
        );
        // The panel behind keeps its chat: on a phone the draft lies over it.
        expect(controller.shownDraft('c1'), isNull);

        await tester.enterText(field, 'Shorter');
        await tester.pump();
        await tester.tap(_key('kapy-ai-draft-send'));
        await tester.pump();
        expect(ai.calls.last, 'askAboutDraft:c1:k7f2:Shorter');

        await tester.tap(_key('kapy-ai-draft-back'));
        await tester.pumpAndSettle();
        expect(_key('kapy-ai-draft-screen'), findsNothing);
        expect(_card, findsOneWidget);
      },
    );
  });

  group('the chats’ search', () {
    test('a match in a draft reads without its marks or its id', () {
      final chat = _chat(_oneVersion);
      expect(
        kapyChatMatchLine(chat, 'packing list for lisbon'),
        isNot(contains(':::')),
      );
      final line = kapyChatMatchLine(chat, 'swimsuit')!;
      expect(line, contains('Swimsuit, in case the hotel pool is open'));
      expect(line, isNot(contains(':::')));
      expect(line, isNot(contains('{#')));
      // Its marks are not words a search finds.
      expect(kapyChatsMatching([chat], 'k7f2'), isEmpty);
      expect(kapyChatMatchLine(chat, 'page'), isNull);
    });
  });

  group('goldens', () {
    final frame = GlobalKey();

    Future<void> shoot(
      WidgetTester tester,
      String name,
      Widget Function(BuildContext context) child, {
      required Brightness brightness,
      required bool phone,
      double? width,
      double height = 860,
    }) async {
      width ??= phone ? 390.0 : 380.0;
      tester.view.physicalSize = Size(width + 40, height + 40);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => Container(
                  key: frame,
                  width: width,
                  height: height,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: context.palette.sidebarBackground,
                    border: Border.all(color: context.palette.separator),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: child(context),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await expectLater(
        find.byKey(frame),
        matchesGoldenFile('goldens/kapy_ai_draft_$name.png'),
      );
    }

    for (final brightness in Brightness.values) {
      for (final phone in [false, true]) {
        final where = '${phone ? 'phone' : 'desktop'}_${brightness.name}';
        testWidgets('the cards in the chat, $where', (tester) async {
          final ai = _ai(_twoVersions);
          final controller = _controller();
          await shoot(
            tester,
            'card_$where',
            (context) => _panel(ai, controller, inSheet: phone),
            brightness: brightness,
            phone: phone,
          );
        });
        testWidgets('a card while its draft is written, $where', (
          tester,
        ) async {
          await shoot(
            tester,
            'writing_$where',
            (context) => Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topCenter,
                child: KapyDraftCard(
                  page: _writingPage(),
                  writing: true,
                  touch: phone,
                ),
              ),
            ),
            brightness: brightness,
            phone: phone,
            height: 120,
          );
        });
        if (!phone) {
          testWidgets('the draft beside the chat, ${brightness.name}', (
            tester,
          ) async {
            final ai = _ai(_twoVersions);
            await shoot(
              tester,
              'beside_${brightness.name}',
              (context) => KapyDraftView(
                kapyAi: ai,
                chatId: 'c1',
                draftId: 'k7f2',
                layout: KapyDraftLayout.beside,
                noteBeside: (id: 'n1', title: 'Trip budget'),
                onClose: () {},
                onOpenNote: (_) {},
                now: () => _now,
              ),
              brightness: brightness,
              phone: false,
              width: 488,
            );
          });
        }
        testWidgets('the draft open, $where', (tester) async {
          final ai = _ai(_twoVersions);
          final controller = _controller()..showDraft('c1', 'k7f2');
          await shoot(
            tester,
            'panel_$where',
            (context) => phone
                ? KapyDraftView(
                    kapyAi: ai,
                    chatId: 'c1',
                    draftId: 'k7f2',
                    layout: KapyDraftLayout.screen,
                    onClose: () {},
                    onOpenNote: (_) {},
                    now: () => _now,
                  )
                : _panel(ai, controller),
            brightness: brightness,
            phone: phone,
          );
        });
      }
    }
  });
}
