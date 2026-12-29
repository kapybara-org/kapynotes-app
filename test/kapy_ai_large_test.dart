import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_chats.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_draft.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_mentions.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'support/back_forward.dart';
import 'test_fonts.dart';

/// Kapy AI's large view (KAP-1068, step 3a): made large from the panel, a
/// sheet the size of the window with the chats at its left, the chat in the
/// middle and an open draft at its right; Esc back step by step; the chat's
/// More; Latest; and the mark on a chat that holds a draft.

final _now = DateTime(2026, 11, 17, 12);

const _plan =
    'Here’s a plan for your first three days, built around your flights and '
    'the hotel’s check-in from 3 PM. Sintra stays on Saturday, once the train '
    'tickets are booked.\n\n'
    ':::page Lisbon, day by day {#d1}\n'
    '### Friday · arrive\n'
    '- [ ] Land at 11:40 AM, taxi to the hotel\n'
    '- [ ] Check in from 3 PM, breakfast included\n'
    '- [ ] Sunset at Senhora do Monte\n'
    '### Saturday · Sintra\n'
    '- [ ] Book the Sintra train tickets\n'
    '- [ ] Ask Ana which palace to skip\n'
    '- [ ] Train from Rossio at 9:11 AM\n'
    '### Sunday · Belém\n'
    '- [ ] Jerónimos Monastery, opens 9:30 AM\n'
    '- [ ] Pastéis de Belém by the river\n'
    '\n'
    '### What it costs\n'
    '| Item | Where | Cost |\n'
    '| :--- | :--- | ---: |\n'
    '| Flights for two | Lisbon trip | €412 |\n'
    '| Hotel, 7 nights | Lisbon trip | €896 |\n'
    '| Sintra trains | Not booked yet | — |\n'
    '| **Total** | | **€1,308** |\n'
    ':::\n\n'
    'What’s booked so far: the flights and the hotel. The Sintra trains are '
    'still to book.';

KapyMessage _question(String id, String text) =>
    KapyMessage(id: id, role: KapyRole.user, text: text, at: _now);

KapyMessage _answer(
  String id,
  String text, {
  List<KapyNoteRef> read = const [],
}) => KapyMessage(
  id: id,
  role: KapyRole.assistant,
  text: text,
  at: DateTime(2026, 11, 17, 10, 14),
  model: KapyModel.cloud,
  matching: read.length,
  read: read,
);

KapyNoteRef _read(String id, String title) =>
    KapyNoteRef(noteId: id, title: title, edited: DateTime(2026, 11, 16));

final _lisbonMessages = [
  _question('q1', 'What is still left to book for Lisbon?'),
  _answer(
    'a1',
    'Two things are still open in your Lisbon trip note: the Sintra train '
        'tickets, and asking Ana which palace to skip.',
    read: [_read('n1', 'Lisbon trip')],
  ),
  _question('q2', 'Plan my first three days around the flights and the hotel'),
  _answer(
    'a2',
    _plan,
    read: [
      _read('n1', 'Lisbon trip'),
      _read('n2', 'Trip budget'),
      _read('n3', 'Sintra ideas'),
    ],
  ),
];

KapyChat _chat(
  String id,
  String title, {
  DateTime? at,
  List<KapyMessage> messages = const [],
}) => KapyChat(
  id: id,
  title: title,
  createdAt: at ?? _now,
  updatedAt: at ?? _now,
  model: KapyModel.cloud,
  messages: messages,
);

String _draftAnswer(String title, String id) =>
    'Here it is.\n\n:::page $title {#$id}\n'
    '${[for (var i = 1; i <= 7; i++) '- [ ] Step $i of $title'].join('\n')}\n'
    ':::';

List<KapyChat> _chats() => [
  _chat('lisbon', 'What is left for Lisbon', messages: _lisbonMessages),
  _chat(
    'pricing',
    'Pricing page copy, shorter',
    at: DateTime(2026, 11, 17, 9),
    messages: [
      _question('p1', 'Make the pricing copy shorter'),
      _answer('p2', _draftAnswer('Pricing page', 'p9')),
    ],
  ),
  _chat(
    'arjun',
    'Questions for the call with Arjun',
    at: DateTime(2026, 11, 16, 15),
    messages: [
      _question('r1', 'What should I ask Arjun?'),
      _answer('r2', 'Ask about the launch date and the budget.'),
    ],
  ),
  _chat(
    'flat',
    'Flat move checklist',
    at: DateTime(2026, 11, 11, 18),
    messages: [
      _question('f1', 'A checklist for the move'),
      _answer('f2', _draftAnswer('Flat move', 'f9')),
    ],
  ),
  _chat('books', 'Book ideas for February', at: DateTime(2026, 11, 10, 8)),
  _chat('gifts', 'Gift ideas for Ana', at: DateTime(2026, 10, 30, 8)),
  _chat(
    'standup',
    'Standup notes, the week in short',
    at: DateTime(2026, 10, 24, 8),
  ),
];

FakeKapyAi _ai({List<KapyChat>? chats, String current = 'lisbon'}) {
  final list = chats ?? _chats();
  final ai =
      FakeKapyAi(
        pro: true,
        usage: CloudUsage(
          remaining: 412,
          limit: 500,
          resetsAt: DateTime(2026, 12),
        ),
        chatList: list,
      )..set(
        model: KapyModel.cloud,
        current: list.firstWhere((chat) => chat.id == current),
      );
  addTearDown(ai.dispose);
  return ai;
}

KapyAiPanelController _controller({bool large = true}) {
  final controller = KapyAiPanelController()..open(noteId: 'n1', large: large);
  addTearDown(controller.dispose);
  return controller;
}

const _titles = {
  'n1': 'Lisbon trip',
  'n2': 'Trip budget',
  'n3': 'Sintra ideas',
};

Widget _panel(
  FakeKapyAi ai,
  KapyAiPanelController controller, {
  ValueChanged<String>? onOpenNote,
  Map<String, String> titles = _titles,
}) => KapyAiPanel(
  kapyAi: ai,
  controller: controller,
  noteOf: (id) => switch (titles[id]) {
    final title? => (title: title, archived: false),
    null => null,
  },
  onOpenNote: onOpenNote ?? (_) {},
  onManageAccounts: () {},
  onClose: controller.close,
  onAddToNote: (_) => true,
  addToNoteTitle: 'Lisbon trip',
  mentionPlace: () => KapyMentionPlace(
    notes: const [],
    today: _now,
    notesOnDay: (_) => const [],
  ),
  largeShortcut: '⌥⌘J',
  now: () => _now,
);

/// The app around the panel as a computer has it: the page, with Kapy AI
/// beside it or, made large, over the window.
Widget _app(
  FakeKapyAi ai,
  KapyAiPanelController controller, {
  Brightness brightness = Brightness.light,
  ValueChanged<String>? onOpenNote,
  Map<String, String> titles = _titles,
}) => MaterialApp(
  theme: brightness == Brightness.dark ? KapyTheme.dark() : KapyTheme.light(),
  debugShowCheckedModeBanner: false,
  home: Scaffold(
    body: KapyAiDock(
      kapyAi: ai,
      controller: controller,
      panel: _panel(ai, controller, onOpenNote: onOpenNote, titles: titles),
      child: Builder(
        builder: (context) => ColoredBox(
          key: const ValueKey('page'),
          color: context.palette.editorBackground,
          child: const Center(child: Text('The page')),
        ),
      ),
    ),
  ),
);

void _window(WidgetTester tester, {Size size = const Size(1440, 900)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Finder _key(String key) => find.byKey(ValueKey(key));

Finder get _large => _key('kapy-ai-large');
Finder get _sheet => _key('kapy-ai-large-sheet');
Finder get _draftBeside => _key('kapy-ai-large-draft');
Finder get _card => _key('kapy-ai-draft-card-d1');

String? _hint(WidgetTester tester) =>
    tester.widget<TextField>(_key('kapy-ai-field')).decoration?.hintText;

/// The large view on a 1440 × 900 window, a draft open at the right or not,
/// as the goldens draw it.
Future<void> pumpLargeView(
  WidgetTester tester, {
  required Brightness brightness,
  required bool draft,
}) async {
  asDesktop();
  _window(tester);
  final ai = _ai();
  final controller = _controller();
  if (draft) controller.showDraft('lisbon', 'd1');
  controller.composer.text =
      'Move Sintra to Sunday and add what each day costs';
  await tester.pumpWidget(_app(ai, controller, brightness: brightness));
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  group('opening and back', () {
    testWidgets(
      'Large view in the panel’s header makes it a sheet over the window, '
      'the same panel, and Back to the panel puts it back',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        asDesktop();
        _window(tester);
        final controller = _controller(large: false);
        await tester.pumpWidget(_app(_ai(), controller));
        expect(_large, findsNothing);
        await tester.enterText(_key('kapy-ai-field'), 'Half typed');
        await tester.pump();

        final button = _key('kapy-ai-large-view');
        expect(
          tester
              .widget<Tooltip>(
                find.descendant(of: button, matching: find.byType(Tooltip)),
              )
              .message,
          'Large view  ⌥⌘J',
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(controller.isLarge, isTrue);
        expect(_sheet, findsOneWidget);
        expect(_large, findsOneWidget);
        expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
        // The sheet stands 24 in from the window's edges.
        expect(tester.getRect(_large), const Rect.fromLTWH(24, 24, 1392, 852));
        expect(find.text('Half typed'), findsOneWidget);

        await tester.tap(_key('kapy-ai-panel-view'));
        await tester.pumpAndSettle();
        expect(controller.isLarge, isFalse);
        expect(controller.isOpen, isTrue);
        expect(_sheet, findsNothing);
        expect(_large, findsNothing);
        expect(find.text('Half typed'), findsOneWidget);
      },
    );

    testWidgets('a window too narrow for it keeps the panel, and widened '
        'again it draws, opened before or after', (tester) async {
      _window(tester, size: const Size(400, 800));
      final controller = _controller(large: false);
      await tester.pumpWidget(_app(_ai(), controller));
      expect(_key('kapy-ai-large-view'), findsNothing);
      controller.enlarge();
      await tester.pumpAndSettle();
      expect(_large, findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
      controller.leaveLarge();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1100, 800);
      await tester.pumpAndSettle();
      controller.enlarge();
      await tester.pumpAndSettle();
      expect(_large, findsOneWidget);
      expect(tester.getRect(_large).width, 1100 - 48);

      tester.view.physicalSize = const Size(400, 800);
      await tester.pumpAndSettle();
      expect(_large, findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
      expect(controller.isLarge, isTrue);
      tester.view.physicalSize = const Size(1100, 800);
      await tester.pumpAndSettle();
      expect(_large, findsOneWidget);
      expect(tester.getRect(_large).width, 1100 - 48);
      expect(_key('kapy-ai-large-view'), findsNothing);
    });

    testWidgets('a click on the dimmed app goes back to the panel', (
      tester,
    ) async {
      _window(tester);
      final controller = _controller();
      await tester.pumpWidget(_app(_ai(), controller));
      await tester.tapAt(const Offset(8, 450));
      await tester.pumpAndSettle();
      expect(controller.isLarge, isFalse);
      expect(controller.isOpen, isTrue);
    });

    testWidgets('× closes Kapy AI, and opened again it is the panel', (
      tester,
    ) async {
      _window(tester);
      final controller = _controller();
      await tester.pumpWidget(_app(_ai(), controller));
      await tester.tap(_key('kapy-ai-close'));
      await tester.pumpAndSettle();
      expect(controller.isOpen, isFalse);
      expect(_sheet, findsNothing);
      controller.open(noteId: 'n1');
      await tester.pumpAndSettle();
      expect(controller.isLarge, isFalse);
      expect(_large, findsNothing);
    });
  });

  group('three columns', () {
    testWidgets('the chats at the left, the chat in the middle at a width '
        'that reads well, and the chat takes the room with no draft open', (
      tester,
    ) async {
      _window(tester);
      await tester.pumpWidget(_app(_ai(), _controller()));
      final chats = _key('kapy-ai-large-chats');
      expect(tester.getRect(chats), const Rect.fromLTWH(24, 24, 248, 852));
      for (final inside in [
        find.text('Kapy AI'),
        _key('kapy-ai-new-chat'),
        _key('kapy-ai-chat-search'),
        find.text('Today'),
        find.text('Yesterday'),
        find.text('Chats sync across your devices'),
      ]) {
        expect(find.descendant(of: chats, matching: inside), findsOneWidget);
      }

      final header = _key('kapy-ai-large-header');
      expect(
        find.descendant(
          of: header,
          matching: find.text('What is left for Lisbon'),
        ),
        findsOneWidget,
      );
      for (final key in [
        'kapy-ai-panel-view',
        'kapy-ai-chat-more',
        'kapy-ai-close',
      ]) {
        expect(find.descendant(of: header, matching: _key(key)), findsOne);
      }
      // The panel's own header, with its list toggle, is not there.
      expect(_key('kapy-ai-chats'), findsNothing);
      expect(_key('kapy-ai-large-view'), findsNothing);

      expect(_draftBeside, findsNothing);
      final words = find.textContaining('Two things are still open');
      const middle = (24 + 248 + 1416) / 2;
      expect(tester.getRect(words).width, lessThanOrEqualTo(576));
      expect(tester.getRect(words).left, closeTo(middle - 576 / 2, 1));
      // Every control of the composer is there: it is the same composer.
      for (final key in [
        'kapy-ai-field',
        'kapy-ai-model-button',
        'kapy-ai-add',
        'kapy-ai-attach',
        'kapy-ai-send',
      ]) {
        expect(_key(key), findsOneWidget, reason: key);
      }
      expect(find.text('From 1 credit'), findsOneWidget);
      final composer = tester.getRect(_key('kapy-ai-composer-card'));
      expect(composer.width, 576);
      expect(composer.center.dx, closeTo(middle, 1));
    });

    testWidgets('the notes an answer read are a row of chips that open them; '
        'a note gone or hidden is named as gone', (tester) async {
      _window(tester);
      final opened = <String>[];
      await tester.pumpWidget(
        _app(
          _ai(),
          _controller(),
          onOpenNote: opened.add,
          titles: const {'n1': 'Lisbon trip', 'n2': 'Trip budget'},
        ),
      );
      expect(_key('kapy-ai-read-chips'), findsNWidgets(2));
      expect(find.text('Read the 3 matching notes'), findsOneWidget);
      final chip = _key('kapy-ai-read-n2');
      expect(tester.getSize(chip).height, 26);
      await tester.tap(chip);
      expect(opened, ['n2']);
      await tester.tap(_key('kapy-ai-read-n3'));
      expect(opened, ['n2']);
      expect(find.text('Note not available'), findsOneWidget);
    });

    testWidgets('a draft opens at the right; its card says so, and the '
        'composer asks to change it', (tester) async {
      _window(tester);
      final controller = _controller();
      await tester.pumpWidget(_app(_ai(), controller));
      expect(_hint(tester), isNot(kapyAiHintBesideDraft));
      await tester.tap(_card);
      await tester.pumpAndSettle();
      expect(controller.shownDraft('lisbon'), 'd1');
      expect(
        tester.getRect(_draftBeside),
        const Rect.fromLTWH(1416 - 488, 24, 488, 852),
      );
      expect(
        find.descendant(
          of: _draftBeside,
          matching: find.text('Version 1 of 1'),
        ),
        findsOneWidget,
      );
      for (final key in [
        'kapy-ai-draft-copy',
        'kapy-ai-draft-save',
        'kapy-ai-draft-close',
      ]) {
        expect(
          find.descendant(of: _draftBeside, matching: _key(key)),
          findsOne,
        );
      }
      // The chat stays beside it, and its card says where the draft is.
      expect(find.textContaining('Two things are still open'), findsOneWidget);
      expect(find.text('Shown on the right'), findsOneWidget);
      expect(_hint(tester), kapyAiHintBesideDraft);

      await tester.tap(_key('kapy-ai-draft-close'));
      await tester.pumpAndSettle();
      expect(_draftBeside, findsNothing);
      expect(find.text('Shown on the right'), findsNothing);
    });

    testWidgets('with no room beside the chat, the draft takes its place', (
      tester,
    ) async {
      _window(tester, size: const Size(1100, 800));
      final controller = _controller()..showDraft('lisbon', 'd1');
      await tester.pumpWidget(_app(_ai(), controller));
      expect(_draftBeside, findsNothing);
      expect(_key('kapy-ai-draft'), findsOneWidget);
      expect(find.textContaining('Two things are still open'), findsNothing);
      expect(_key('kapy-ai-large-chats'), findsOneWidget);
      expect(_key('kapy-ai-field'), findsOneWidget);
    });

    testWidgets('a chat picked at the left opens in the middle, and New chat '
        'starts one', (tester) async {
      _window(tester);
      final ai = _ai();
      final controller = _controller()..showDraft('lisbon', 'd1');
      await tester.pumpWidget(_app(ai, controller));
      await tester.tap(_key('kapy-ai-chat-arjun'));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('openChat:arjun'));
      expect(
        find.descendant(
          of: _key('kapy-ai-large-header'),
          matching: find.text('Questions for the call with Arjun'),
        ),
        findsOneWidget,
      );
      expect(_draftBeside, findsNothing);

      await tester.tap(_key('kapy-ai-new-chat'));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('newChat'));
      expect(find.text('New chat'), findsOneWidget);
      expect(_key('kapy-ai-empty-line'), findsOneWidget);
    });
  });

  group('Esc', () {
    testWidgets(
      'picker, then stop, then the draft, then back to the panel, then close',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        asDesktop();
        _window(tester);
        final ai = _ai();
        final controller = _controller()..showDraft('lisbon', 'd1');
        await tester.pumpWidget(_app(ai, controller));
        await tester.tap(_key('kapy-ai-model-button'));
        await tester.pump();
        expect(_key('kapy-ai-picker'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_key('kapy-ai-picker'), findsNothing);
        expect(_draftBeside, findsOneWidget);

        ai.set(answering: true);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(ai.calls, contains('stopAnswer'));
        expect(_draftBeside, findsOneWidget);

        ai.set(answering: false);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_draftBeside, findsNothing);
        expect(controller.isLarge, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(controller.isLarge, isFalse);
        expect(controller.isOpen, isTrue);
        expect(_sheet, findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(controller.isOpen, isFalse);
      },
    );
  });

  group('back and forward', () {
    testWidgets(
      'step between the chats opened, an open draft first going back',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        asDesktop();
        _window(tester);
        final ai = _ai();
        final controller = _controller();
        await tester.pumpWidget(_app(ai, controller));
        await tester.tap(_key('kapy-ai-chat-arjun'));
        await tester.pumpAndSettle();
        await tester.tap(_key('kapy-ai-chat-flat'));
        await tester.pumpAndSettle();
        expect(ai.current?.id, 'flat');
        final middle = _key('kapy-ai-large-header');

        controller.showDraft('flat', 'f9');
        await tester.pumpAndSettle();
        await stepOver(tester, middle, BackForwardStep.back, StepBy.button);
        expect(controller.shownDraft('flat'), isNull);
        expect(ai.current?.id, 'flat');

        await stepOver(tester, middle, BackForwardStep.back, StepBy.button);
        expect(ai.current?.id, 'arjun');
        await stepOver(tester, middle, BackForwardStep.back, StepBy.button);
        expect(ai.current?.id, 'lisbon');
        await stepOver(tester, middle, BackForwardStep.forward, StepBy.button);
        expect(ai.current?.id, 'arjun');
        await stepOver(tester, middle, BackForwardStep.forward, StepBy.button);
        expect(ai.current?.id, 'flat');
        expect(controller.isLarge, isTrue);
      },
    );
  });

  group('More', () {
    testWidgets(
      'Rename renames the chat in the title’s place, and Esc keeps its name',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        asDesktop();
        _window(tester);
        final ai = _ai();
        final controller = _controller();
        await tester.pumpWidget(_app(ai, controller));
        Future<void> rename() async {
          await tester.tap(_key('kapy-ai-chat-more'));
          await tester.pumpAndSettle();
          await tester.tap(_key('kapy-ai-chat-rename'));
          await tester.pumpAndSettle();
        }

        await rename();
        final field = _key('kapy-ai-chat-title-field');
        expect(field, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        expect(controller.isLarge, isTrue);
        expect(
          ai.calls.where((call) => call.startsWith('renameChat')),
          isEmpty,
        );

        await rename();
        await tester.enterText(field, '  Lisbon, what is left ');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(ai.calls, contains('renameChat:lisbon:Lisbon, what is left'));
        expect(field, findsNothing);
      },
    );

    testWidgets('Delete asks in the title’s place, and Cancel keeps the chat', (
      tester,
    ) async {
      _window(tester);
      final ai = _ai();
      await tester.pumpWidget(_app(ai, _controller()));
      Future<void> delete() async {
        await tester.tap(_key('kapy-ai-chat-more'));
        await tester.pumpAndSettle();
        await tester.tap(_key('kapy-ai-chat-delete'));
        await tester.pumpAndSettle();
      }

      await delete();
      expect(find.text('Delete this chat? This can’t be undone.'), findsOne);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ai.calls, isNot(contains('deleteChat:lisbon')));

      await delete();
      await tester.tap(_key('kapy-ai-chat-delete'));
      await tester.pumpAndSettle();
      expect(ai.calls, contains('deleteChat:lisbon'));
      expect(_key('kapy-ai-chat-lisbon'), findsNothing);
    });
  });

  group('Latest', () {
    testWidgets('shows while the chat is scrolled up, and takes it down to '
        'the newest words', (tester) async {
      _window(tester);
      final long = [
        for (var i = 0; i < 12; i++) ...[
          _question('lq$i', 'Question $i about the trip'),
          _answer(
            'la$i',
            List.filled(6, 'Answer $i, a long line about Lisbon.').join(' '),
          ),
        ],
      ];
      final ai = _ai(
        chats: [_chat('lisbon', 'What is left for Lisbon', messages: long)],
      );
      await tester.pumpWidget(_app(ai, _controller()));
      final latest = _key('kapy-ai-latest');
      expect(latest, findsNothing);

      await tester.drag(
        find.textContaining('Answer 11,'),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      expect(latest, findsOneWidget);
      expect(find.text('Latest'), findsOneWidget);

      await tester.tap(latest);
      await tester.pumpAndSettle();
      expect(latest, findsNothing);
      expect(
        tester.getRect(find.textContaining('Answer 11,')).bottom,
        lessThan(tester.getRect(_key('kapy-ai-composer-card')).top),
      );
    });
  });

  group('the draft mark', () {
    testWidgets('a chat that holds a draft carries a small mark, in the '
        'large view and in the panel’s list', (tester) async {
      _window(tester);
      final ai = _ai();
      await tester.pumpWidget(_app(ai, _controller()));
      for (final id in ['lisbon', 'pricing', 'flat']) {
        expect(_key('kapy-ai-chat-draft-$id'), findsOneWidget, reason: id);
      }
      for (final id in ['arjun', 'books', 'gifts', 'standup']) {
        expect(_key('kapy-ai-chat-draft-$id'), findsNothing, reason: id);
      }
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp('Has a draft')), findsNWidgets(3));
      semantics.dispose();

      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: KapyAiChats(kapyAi: ai, now: _now, onOpened: () {}),
            ),
          ),
        ),
      );
      expect(_key('kapy-ai-chat-draft-pricing'), findsOneWidget);
      expect(_key('kapy-ai-chat-draft-arjun'), findsNothing);
    });
  });

  group('Hidden Notes', () {
    testWidgets('while locked, an answer shows only its words: a link to a '
        'hidden note, its picture and its chip', (tester) async {
      _window(tester);
      var open = true;
      final ai = _ai(
        chats: [
          _chat(
            'lisbon',
            'What is left for Lisbon',
            messages: [
              _question('q1', 'Where did I write about the trip?'),
              _answer(
                'a1',
                'In [your diary](kapy:note/diary), with ![the ticket]'
                    '(kapy:media/diary/aa11) beside it.',
                read: [_read('diary', 'Diary')],
              ),
            ],
          ),
        ],
      )..linkedNoteOf = (id) => id == 'diary' && open ? 'Diary' : null;
      final controller = _controller();
      await tester.pumpWidget(
        _app(ai, controller, titles: const {'diary': 'Diary'}),
      );
      expect(find.textContaining('In Diary,', findRichText: true), findsOne);

      open = false;
      ai.set();
      await tester.pumpWidget(_app(ai, controller, titles: const {}));
      await tester.pump();
      expect(find.textContaining('Diary', findRichText: true), findsNothing);
      expect(
        find.textContaining('In your diary,', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('the ticket', findRichText: true), findsOne);
      expect(find.byType(Image), findsNothing);
      expect(find.text('Note not available'), findsOneWidget);
    });
  });

  group('goldens', () {
    for (final brightness in Brightness.values) {
      testWidgets(
        'the large view with a draft open, ${brightness.name}',
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
        (tester) async {
          await pumpLargeView(tester, brightness: brightness, draft: true);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/kapy_ai_large_view_${brightness.name}.png',
            ),
          );
        },
      );
    }
    testWidgets(
      'the large view with no draft open, light',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        await pumpLargeView(tester, brightness: Brightness.light, draft: false);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/kapy_ai_large_view_no_draft_light.png'),
        );
      },
    );
  });
}
