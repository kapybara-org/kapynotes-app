import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/system_share.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_draft.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_post.dart' show PostMark;
import 'package:kapy_notes/ui/share_dialog.dart'
    show PostOpenButton, debugOpenPostLink;
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'post_marks.dart';
import 'test_fonts.dart';

/// Drafts beside the chat (KAP-1068): the card in the chat, fixed while it
/// streams; the draft in the chat's place in the panel; its versions, the
/// person's own changes, a change asked for, Save as a note with Undo, Esc,
/// and Hidden Notes. On a phone, where it opens over everything, they are
/// in kapy_ai_phone_test.dart.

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
      expect(ai.calls.last, 'askAboutDraft:c1:k7f2:Add an umbrella:a1');
      expect(ai.calls.where((call) => call.startsWith('ask:')), isEmpty);
    });

    testWidgets('a question asked beside an earlier version changes that '
        'version', (tester) async {
      final ai = _ai(_twoVersions);
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await tester.tap(_card.last);
      await tester.pumpAndSettle();
      await tester.tap(_key('kapy-ai-draft-version-back'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('kapy-ai-field'), 'Add an umbrella');
      await tester.pump();
      await tester.tap(_key('kapy-ai-send'));
      await tester.pump();
      expect(ai.calls.last, 'askAboutDraft:c1:k7f2:Add an umbrella:a1');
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
      // As the app does: the question shows in the chat first, and then the
      // notice holds its answer up.
      ai.set(
        current: _chat([..._oneVersion, _question('q2', 'Add an umbrella')]),
      );
      await tester.pump();
      expect(_draft, findsOneWidget);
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

  group('a post (KAP-1079)', () {
    const day =
        'My day\nRan 5k after work, first run in a while. The team shipped '
        'the export fix before lunch.';
    const said = 'Ran 5k after work, first run in a while.';
    const added = 'We raised a big funding round from investors.';

    String post(
      PostNetwork network,
      String text, {
      String? another = 'the export fix',
    }) =>
        ':::page ${network.title} {#p1 post=${network.wire}}\n$text\n:::'
        '${another == null ? '' : '\nAnother post: $another'}';

    List<KapyMessage> posts({
      String? another = 'the export fix',
      bool withX = false,
    }) => [
      _question('q1', 'Make a post from my day.'),
      _answer(
        'a1',
        post(PostNetwork.linkedin, '$said $added', another: another),
      ),
      if (withX) ...[
        _question('q2', 'The same post for X.'),
        _answer('a2', post(PostNetwork.x, said, another: null)),
      ],
    ];

    FakeKapyAi postAi(List<KapyMessage> messages, {bool readable = true}) =>
        _ai(messages)..postNotesText = {if (readable) 'p1': day};

    Future<void> openPost(WidgetTester tester, FakeKapyAi ai) async {
      tester.view
        ..physicalSize = const Size(600, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(_panel(ai, _controller())));
      await tester.tap(_key('kapy-ai-draft-card-p1').last);
      await tester.pumpAndSettle();
    }

    testWidgets("a note's post offers another from this note", (tester) async {
      final ai = postAi(posts())..postsFromDay = false;
      await openPost(tester, ai);
      expect(
        find.text('Another post from this note: the export fix'),
        findsOneWidget,
      );
      expect(find.textContaining('from this day'), findsNothing);
    });

    testWidgets('chooses its network, marks what the note never said, and '
        'offers the story it left out, for a credit', (tester) async {
      final ai = postAi(posts());
      await openPost(tester, ai);
      expect(_key('post-networks'), findsOneWidget);
      final marks = {
        for (final network in PostNetwork.values.where(PostMark.has))
          _key('post-mark-${network.wire}').evaluate().length,
      };
      expect(marks, hasLength(1), reason: 'all three marks, or none');
      expect(_key('post-mark-linkedin'), findsNothing);
      for (final network in PostNetwork.values) {
        expect(_key('post-network-${network.wire}'), findsOneWidget);
        if (network == PostNetwork.x && marks.single == 1) {
          expect(_key('post-network-label-x'), findsNothing);
          continue;
        }
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.descendant(
                  of: _key('post-network-label-${network.wire}'),
                  matching: find.byType(RichText),
                ),
              )
              .didExceedMaxLines,
          isFalse,
          reason: '${network.label} whole in the panel',
        );
      }
      expect(
        tester
            .getSemantics(_key('post-network-linkedin'))
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      expect(_key('post-not-in-note'), findsOneWidget);
      expect(find.text('Not in your note'), findsOneWidget);
      final shown = tester.widget<Text>(_key('post-text')).semanticsLabel!;
      expect(shown, contains(said));
      expect(shown, contains(added), reason: 'nothing is dropped');
      expect(shown, isNot(contains('Another post')));
      expect(
        find.text('Another post from this day: the export fix'),
        findsOneWidget,
      );
      expect(find.text(' · 1 credit ›'), findsOneWidget);

      await tester.tap(_key('post-another'));
      await tester.pump();
      expect(ai.calls, contains('makeAnotherPost:c1:p1:the export fix'));

      await tester.tap(_key('post-network-x'));
      await tester.pump();
      expect(ai.calls, contains('writePostFor:c1:p1:x'));
    });

    testWidgets('a network written already comes back without asking, and X '
        'counts its characters', (tester) async {
      final ai = postAi(posts(withX: true));
      await openPost(tester, ai);
      expect(find.text('${said.length} of 280 characters'), findsOneWidget);
      expect(_key('post-another'), findsNothing);

      await tester.tap(_key('post-network-linkedin'));
      await tester.pumpAndSettle();
      expect(
        ai.calls.where((call) => call.startsWith('writePostFor')),
        isEmpty,
      );
      expect(_key('post-not-in-note'), findsOneWidget);
      expect(find.textContaining('of 280 characters'), findsNothing);
    });

    /// The links a post's main button opened, each opening as [opens].
    List<Uri> openedLinks({bool opens = true}) {
      final opened = <Uri>[];
      final before = debugOpenPostLink;
      debugOpenPostLink = (link) async {
        opened.add(link);
        return opens;
      };
      addTearDown(() => debugOpenPostLink = before);
      return opened;
    }

    testWidgets('its way out: Open LinkedIn copies the post and opens '
        'LinkedIn to paste it into, Copy stands beside it, quiet, and Save as '
        'a note waits behind More', (tester) async {
      final copied = _clipboard(tester);
      final opened = openedLinks();
      final ai = postAi(posts());
      await openPost(tester, ai);
      final open = _key('post-open');
      expect(tester.widget(open), isA<FilledButton>());
      expect(find.text('Open LinkedIn'), findsOneWidget);
      expect(_key('kapy-ai-draft-copy'), findsOneWidget);
      expect(
        tester.getRect(_key('kapy-ai-draft-copy')).left,
        greaterThan(tester.getRect(open).right),
      );
      expect(_key('kapy-ai-draft-save'), findsNothing);
      expect(find.text('Save as a note'), findsNothing);
      expect(
        tester.widget<Text>(_key('post-open-line')).data,
        postOpenLine(PostNetwork.linkedin),
      );

      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(copied(), contains(said));
      expect(copied(), contains(added));
      expect(opened, [Uri.parse('https://www.linkedin.com/feed/')]);
      expect(find.text('Copied'), findsNothing, reason: 'LinkedIn opened');

      await tester.tap(_key('kapy-ai-draft-more'));
      await tester.pumpAndSettle();
      expect(find.text('Save as a note'), findsOneWidget);
      await tester.tap(_key('kapy-ai-draft-save-new'));
      await tester.pumpAndSettle();
      expect(ai.calls.last, startsWith('saveDraftAsNote:p1:'));
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('Open X opens its composer with the post in, and one that '
        "doesn't open leaves it copied and says so", (tester) async {
      final copied = _clipboard(tester);
      final opened = openedLinks(opens: false);
      await openPost(tester, postAi(posts(withX: true)));
      expect(find.text('Open X'), findsOneWidget);
      await tester.tap(_key('post-open'));
      await tester.pumpAndSettle();
      expect(copied(), said);
      expect(opened.single.path, '/intent/post');
      expect(opened.single.queryParameters['text'], said);
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets("an Instagram caption's main button is Copy, alone, and "
        'nothing opens', (tester) async {
      final copied = _clipboard(tester);
      final opened = openedLinks();
      await openPost(
        tester,
        postAi([
          _question('q1', 'Make a post from my day.'),
          _answer('a1', post(PostNetwork.instagram, said, another: null)),
        ]),
      );
      expect(
        find.descendant(of: _key('post-open'), matching: find.text('Copy')),
        findsOneWidget,
      );
      expect(_key('kapy-ai-draft-copy'), findsNothing);
      expect(_key('post-open-line'), findsNothing);
      await tester.tap(_key('post-open'));
      await tester.pumpAndSettle();
      expect(copied(), said);
      expect(opened, isEmpty);
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets("on a phone the main button is the system's sheet, with Copy "
        'beside it; where the sheet fails, the post is copied', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final copied = _clipboard(tester);
      final opened = openedLinks();
      final offered = <String>[];
      var fails = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemShare.channel,
        (call) async {
          offered.add((call.arguments as Map)['text'] as String);
          if (fails) throw PlatformException(code: 'failed');
          return true;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemShare.channel,
          null,
        ),
      );
      await openPost(tester, postAi(posts(withX: true)));
      expect(
        find.descendant(of: _key('post-open'), matching: find.text('Share')),
        findsOneWidget,
      );
      expect(_key('kapy-ai-draft-copy'), findsOneWidget);
      expect(_key('post-open-line'), findsNothing);
      await tester.tap(_key('post-open'));
      await tester.pumpAndSettle();
      expect(offered, [said]);
      expect(copied(), isNull);
      expect(opened, isEmpty);

      fails = true;
      await tester.tap(_key('post-open'));
      await tester.pumpAndSettle();
      expect(copied(), said);
      expect(find.text('Copied as text'), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('a story label the note never said is no row', (tester) async {
      await openPost(tester, postAi(posts(another: 'a big funding round')));
      expect(_key('post-another'), findsNothing);
    });

    testWidgets('while its note is hidden and locked, nothing is checked or '
        'offered from it', (tester) async {
      await openPost(tester, postAi(posts(), readable: false));
      expect(_key('post-networks'), findsOneWidget);
      expect(_key('post-not-in-note'), findsNothing);
      expect(_key('post-another'), findsNothing);
    });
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
      bool marks = false,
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
      if (marks) await loadPostMarks(tester, find.byKey(frame));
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
        if (!phone) {
          testWidgets('a post beside the chat, ${brightness.name}', (
            tester,
          ) async {
            const day =
                'My day\nSent the deck to Arjun this morning. Ran 5k after '
                'work, first run in a while.';
            final ai = _ai([
              _question('q1', 'Make a post from my day.'),
              _answer(
                'a1',
                ':::page Post for LinkedIn {#p1 post=linkedin}\n'
                    'Sent the deck to Arjun this morning. Ran 5k after work, '
                    'first run in a while. Big week for the whole team.\n'
                    ':::\nAnother post: the deck',
              ),
              _question('q2', 'The same post for X.'),
              _answer(
                'a2',
                ':::page Post for X {#p1 post=x}\n'
                    'Sent the deck to Arjun this morning. Ran 5k after work, '
                    'first run in a while.\n:::',
              ),
            ])..postNotesText = {'p1': day};
            await shoot(
              tester,
              'post_beside_${brightness.name}',
              (context) => KapyDraftView(
                kapyAi: ai,
                chatId: 'c1',
                draftId: 'p1',
                layout: KapyDraftLayout.beside,
                noteBeside: (id: 'n1', title: 'My day'),
                share: (context, text, network) =>
                    PostOpenButton(network: network, text: text),
                onClose: () {},
                onOpenNote: (_) {},
                now: () => _now,
              ),
              brightness: brightness,
              phone: false,
              width: 488,
              height: 560,
              marks: true,
            );
            await tester.tap(_key('post-network-linkedin'));
            await tester.pumpAndSettle();
            await expectLater(
              find.byKey(frame),
              matchesGoldenFile(
                'goldens/kapy_ai_draft_post_marked_${brightness.name}.png',
              ),
            );
          });

          testWidgets('an Instagram caption, ${brightness.name}', (
            tester,
          ) async {
            const day =
                'My day\nSent the deck to Arjun this morning. Ran 5k after '
                'work, first run in a while.';
            final ai = _ai([
              _question('q1', 'Make a post from my day.'),
              _answer(
                'a1',
                ':::page Instagram caption {#p1 post=instagram}\n'
                    'Sent the deck to Arjun this morning. Ran 5k after work, '
                    'first run in a while.\n:::',
              ),
            ])..postNotesText = {'p1': day};
            await shoot(
              tester,
              'post_instagram_${brightness.name}',
              (context) => KapyDraftView(
                kapyAi: ai,
                chatId: 'c1',
                draftId: 'p1',
                layout: KapyDraftLayout.beside,
                noteBeside: (id: 'n1', title: 'My day'),
                share: (context, text, network) =>
                    PostOpenButton(network: network, text: text),
                onClose: () {},
                onOpenNote: (_) {},
                now: () => _now,
              ),
              brightness: brightness,
              phone: false,
              width: 488,
              height: 460,
              marks: true,
            );
          });
        }
        // On a phone the draft opens over everything: its pictures are
        // kapy_ai_phone_draft_*, in kapy_ai_phone_test.dart.
        if (!phone) {
          testWidgets('the draft open, $where', (tester) async {
            final ai = _ai(_twoVersions);
            final controller = _controller()..showDraft('c1', 'k7f2');
            await shoot(
              tester,
              'panel_$where',
              (context) => _panel(ai, controller),
              brightness: brightness,
              phone: false,
            );
          });
        }
      }
    }
  });
}
