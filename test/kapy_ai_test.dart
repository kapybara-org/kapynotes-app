import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:kapy_notes/ai/ask_dates.dart';
import 'package:kapy_notes/ai/kapy_actions.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/task_note.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_chats.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_markdown.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart';
import 'package:kapy_notes/ui/kapy_ai/punycode.dart';
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/side_panel.dart';
import 'package:kapy_notes/ui/store_rating_scope.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'kapy_icon_finder.dart';
import 'support/back_forward.dart';
import 'support/store_rating.dart';
import 'test_fonts.dart';

/// The panel, its picker, its chats, its notices and its answers, one piece
/// at a time. Where each sits on the page, and what Settings says about it,
/// is in kapy_ai_app_test.dart.

final _now = DateTime(2026, 11, 17, 12);

KapyChat _chat(
  String id,
  String title, {
  DateTime? at,
  List<KapyMessage> messages = const [],
  KapyModel model = FakeKapyAi.appleIntelligence,
}) => KapyChat(
  id: id,
  title: title,
  createdAt: at ?? _now,
  updatedAt: at ?? _now,
  model: model,
  messages: messages,
);

KapyMessage _question(String text) =>
    KapyMessage(id: 'q', role: KapyRole.user, text: text, at: _now);

KapyMessage _answer(
  String text, {
  KapyModel? model = FakeKapyAi.appleIntelligence,
  List<KapyNoteRef> read = const [],
  int matching = 0,
  int latest = 0,
  bool looked = false,
  List<String> leftOut = const [],
  int? credits,
}) => KapyMessage(
  id: 'a',
  role: KapyRole.assistant,
  text: text,
  at: _now,
  read: read,
  matching: matching,
  latest: latest,
  looked: looked,
  model: model,
  leftOut: leftOut,
  credits: credits,
);

const _codexConnected = KapyAccountState(
  kind: KapyAccountKind.codex,
  status: KapyAccountStatus.connected,
  models: [FakeKapyAi.gpt],
);
const _claudeConnected = KapyAccountState(
  kind: KapyAccountKind.claudeCode,
  status: KapyAccountStatus.connected,
  models: [FakeKapyAi.sonnet],
);
const _routerConnected = KapyAccountState(
  kind: KapyAccountKind.openRouter,
  status: KapyAccountStatus.connected,
  models: [FakeKapyAi.gemini],
  detail: '4f2a',
);

/// The store rating the app around the panel keeps, for a test that reads
/// what it was told.
ToldRating? _rating;

void _ignore(String _) {}

Widget _harness(Widget child) => MaterialApp(
  theme: KapyTheme.dark(),
  debugShowCheckedModeBanner: false,
  builder: (context, child) => StoreRatingScope(rating: _rating, child: child!),
  home: Scaffold(
    body: Center(child: SizedBox(width: 360, height: 700, child: child)),
  ),
);

KapyAiPanel _panel(
  FakeKapyAi ai,
  KapyAiPanelController controller, {
  VoidCallback? onClose,
  VoidCallback? onManage,
  VoidCallback? onSignIn,
  VoidCallback? onUpgrade,
  Map<String, String> titles = const {'n1': 'Trip budget'},
  Set<String> archived = const {},
  void Function(String)? onOpenNote,
  bool compact = false,
  bool inSheet = false,
  bool Function(String noteId)? offersPost,
}) => KapyAiPanel(
  kapyAi: ai,
  controller: controller,
  compact: compact,
  inSheet: inSheet,
  noteOf: (id) => switch (titles[id]) {
    final title? => (title: title, archived: archived.contains(id)),
    null => null,
  },
  onOpenNote: onOpenNote ?? (_) {},
  onManageAccounts: onManage ?? () {},
  onSignIn: onSignIn,
  onUpgrade: onUpgrade == null ? null : () async => onUpgrade(),
  onClose: onClose ?? controller.close,
  now: () => _now,
  offersPost: offersPost,
);

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  for (final by in StepBy.values) {
    testWidgets('${by.name}: a swipe or the mouse buttons go back from the '
        'chat to the chats, and forward to it again', (tester) async {
      asDesktop();
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(FakeKapyAi(), controller)));
      final panel = find.byKey(const ValueKey('kapy-ai-panel'));
      expect(find.text('Kapy AI'), findsOneWidget);

      await stepOver(tester, panel, BackForwardStep.back, by);
      expect(find.text('Chats'), findsOneWidget);
      expect(find.byType(KapyAiChats), findsOneWidget);
      await stepOver(tester, panel, BackForwardStep.back, by);
      expect(find.byType(KapyAiChats), findsOneWidget, reason: 'the first');
      await stepOver(tester, panel, BackForwardStep.forward, by);
      expect(find.byType(KapyAiChats), findsNothing);
      expect(find.text('Kapy AI'), findsOneWidget);
    }, variant: TargetPlatformVariant.desktop());
  }

  group('Punycode', () {
    for (final (host, ascii) in [
      ('bücher.example', 'xn--bcher-kva.example'),
      ('exаmple.com', 'xn--exmple-4nf.com'),
      ('münchen.de', 'xn--mnchen-3ya.de'),
      ('例え.jp', 'xn--r8jz45g.jp'),
      ('пример.рф', 'xn--e1afmkfd.xn--p1ai'),
      ('Ünï.com', 'xn--n-nga1b.com'),
      ('Example.COM', 'example.com'),
      ('a-b.example', 'a-b.example'),
      ('例え。jp', 'xn--r8jz45g.jp'),
    ]) {
      test('$host is $ascii', () => expect(asciiHost(host), ascii));
    }

    test('the RFC 3492 sample strings', () {
      expect(
        punycode('\u4ed6\u4eec\u4e3a\u4ec0\u4e48\u4e0d\u8bf4\u4e2d\u6587'),
        'ihqwcrb4cv8a8dqg056pqjye',
      );
      expect(
        punycode(
          '\u0644\u064a\u0647\u0645\u0627\u0628\u062a\u0643\u0644\u0645'
          '\u0648\u0634\u0639\u0631\u0628\u064a\u061f',
        ),
        'egbpdaj6bu4bxfgehfvwxn',
      );
      expect(punycode('b\u00fccher'), 'bcher-kva');
    });
  });

  group('panel', () {
    testWidgets('asks with the note on screen, untagged, and ↵ sends', (
      tester,
    ) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
      expect(find.textContaining('This note'), findsNothing);
      expect(find.textContaining('opens and closes Kapy AI'), findsNothing);
      expect(find.text('Summarise this note'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-field')),
        'What did I budget?',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(ai.calls, ['ask:What did I budget?:n1']);
      expect(ai.askedMentions.single, isEmpty);
    });

    testWidgets('a screen reader hears each answer once as it lands, and '
        'tells questions from answers', (tester) async {
      final semantics = tester.ensureSemantics();
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              _question('What is left to pack?'),
              _answer('The **rain jacket** and the adapter.'),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      expect(tester.takeAnnouncements(), isEmpty);
      expect(
        find.bySemanticsLabel(RegExp(r'^You asked\nWhat is left to pack\?')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'^Kapy AI answered\n')),
        findsOneWidget,
      );

      ai.set(answering: true);
      await tester.pump();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('kapy-ai-thinking'))),
        matchesSemantics(label: 'Reading your notes…', isLiveRegion: true),
      );

      ai.set(
        answering: false,
        current: _chat(
          'c1',
          'Packing',
          messages: [
            _question('What is left to pack?'),
            _answer('The **rain jacket** and the adapter.'),
            _question('And the chargers?'),
            KapyMessage(
              id: 'a2',
              role: KapyRole.assistant,
              text: 'Both chargers are in the `Tech` note.',
              at: _now,
            ),
          ],
        ),
      );
      await tester.pump();
      expect(
        tester.takeAnnouncements(),
        contains(
          isAccessibilityAnnouncement(
            'Kapy AI answered. Both chargers are in the Tech note.',
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    });

    test('an answer is spoken as it reads, and a long one in part, cut at '
        'a word', () {
      KapyMessage said(String text, {KapyEnd? end}) => KapyMessage(
        id: 'a',
        role: KapyRole.assistant,
        text: text,
        at: _now,
        end: end,
      );
      final spoken = kapySpokenAnswer(said(List.filled(80, 'word').join(' ')));
      expect(spoken, startsWith('Kapy AI answered. word word'));
      expect(spoken, endsWith('word…'));
      expect(spoken.length, lessThan(330));

      expect(
        kapySpokenAnswer(
          said(
            'Costs, see [the sheet](https://example.com/s):\n\n'
            '| Item | Cost |\n|:---|---:|\n| Hotel | 285 |\n\n'
            '- **Food** 250\n1. Tram',
          ),
        ),
        'Kapy AI answered. Costs, see the sheet: Item, Cost. Hotel, 285. '
        'Food 250. Tram.',
      );
      expect(
        kapySpokenAnswer(said('Still to pack', end: KapyEnd.stopped)),
        'Kapy AI stopped. Still to pack.',
      );
      expect(
        kapySpokenAnswer(said('Still to pack', end: KapyEnd.cut)),
        'Kapy AI was cut off. Still to pack.',
      );
      expect(
        kapySpokenAnswer(said('', end: KapyEnd.stopped)),
        'Kapy AI stopped',
      );
    });

    testWidgets('a notice that holds up the question is a live region, so '
        'it is heard as it comes', (tester) async {
      final semantics = tester.ensureSemantics();
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Trip',
            messages: [_question('What did I budget?')],
          ),
          pending: const KapyOffline(),
        );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      final live = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && (widget.properties.liveRegion ?? false),
      );
      expect(
        find.descendant(of: live, matching: find.byType(KapyAiNotice)),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('the latest answer offers its next steps, each asked in one '
        'tap, and none while it is still answering', (tester) async {
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              _question('What is left to pack?'),
              _answer('Still to pack:\n- rain jacket\n- adapter'),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      final followUps = find.byKey(const ValueKey('kapy-ai-follow-ups'));
      expect(
        find.descendant(of: followUps, matching: find.text('Add as tasks')),
        findsOneWidget,
      );
      await tester.tap(find.text('Add as tasks'));
      await tester.pump();
      expect(ai.calls, ['ask:Add these to this note as tasks.:n1']);

      ai.set(answering: true);
      await tester.pump();
      expect(followUps, findsNothing);
    });

    testWidgets('a next step leaves what is typed in the field', (
      tester,
    ) async {
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              _question('What is left to pack?'),
              _answer('Still to pack:\n- rain jacket\n- adapter'),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-field')),
        'And the chargers?',
      );
      await tester.pump();
      await tester.tap(find.text('Add as tasks'));
      await tester.pump();

      expect(ai.calls, ['ask:Add these to this note as tasks.:n1']);
      expect(controller.composer.text, 'And the chargers?');
    });

    testWidgets('an answer stopped part way draws as finished, and copies '
        'as it shows', (tester) async {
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
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              _question('What is left to pack?'),
              KapyMessage(
                id: 'a',
                role: KapyRole.assistant,
                text: 'Still to pack:\n- the **rain jac',
                at: _now,
                model: FakeKapyAi.appleIntelligence,
                end: KapyEnd.stopped,
              ),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      expect(find.textContaining('**'), findsNothing);
      expect(
        find.textContaining('rain jac', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-copy')));
      await tester.pump();
      expect(copied, 'Still to pack:\n- the **rain jac**');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('an answer stopped before any words shows only its Stopped '
        'line', (tester) async {
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Costs',
            messages: [
              _question('What did it cost?'),
              KapyMessage(
                id: 'a',
                role: KapyRole.assistant,
                text: '| Item | Cost |\n| -',
                at: _now,
                model: FakeKapyAi.appleIntelligence,
                end: KapyEnd.stopped,
              ),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      expect(find.textContaining('Stopped'), findsOneWidget);
      expect(find.textContaining('Item'), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-copy')), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-add-to-note')), findsNothing);
    });

    testWidgets('the chat’s words select and copy, questions and answers '
        'alike, and its buttons and lines stay out', (tester) async {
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
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              _question('What is left to pack?'),
              _answer('The rain jacket and the adapter.'),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      final question = find.text('What is left to pack?');
      final answer = find.textContaining('rain jacket', findRichText: true);
      final mouse = await tester.startGesture(
        tester.getTopLeft(question) + const Offset(1, 2),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(tester.getBottomRight(answer) + const Offset(40, 0));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();

      expect(copied, contains('What is left to pack?'));
      expect(copied, contains('The rain jacket and the adapter.'));
      expect(copied, isNot(contains('Copy')));
      expect(copied, isNot(contains('Read')));
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a chat copies a line to each question, answer and list '
        'item, as it reads', (tester) async {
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
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              _question('What is left to pack?'),
              _answer('Two things.\n\n- the rain jacket\n- the adapter'),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      final click = await tester.startGesture(
        tester.getCenter(find.textContaining('Two things', findRichText: true)),
        kind: PointerDeviceKind.mouse,
      );
      await click.up();
      await tester.pumpAndSettle();
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();

      expect(
        copied,
        'What is left to pack?\nTwo things.\n• the rain jacket\n• the adapter',
      );
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a chat copies no chip picked for a question, no line of '
        'what Kapy AI remembered and no line of what it left out', (
      tester,
    ) async {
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
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              KapyMessage(
                id: 'q',
                role: KapyRole.user,
                text: 'What is left to pack?',
                at: _now,
                mentions: const [
                  KapyMention(
                    kind: KapyMentionKind.day,
                    id: '2026-12-05',
                    label: 'Yesterday',
                  ),
                ],
              ),
              _answer(
                'Two things.',
                leftOut: const [
                  'Left out 4 pictures. Kapy AI looks at up to 8 in one answer.',
                ],
              ),
            ],
          ),
        )
        ..memoryNotes['q'] = const KapyMemoryNote(remembered: ['I pack light']);
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.textContaining('Remembered'), findsOneWidget);
      expect(find.byKey(const ValueKey('kapy-ai-left-out')), findsOneWidget);

      final click = await tester.startGesture(
        tester.getCenter(find.textContaining('Two things', findRichText: true)),
        kind: PointerDeviceKind.mouse,
      );
      await click.up();
      await tester.pumpAndSettle();
      final modifier = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();

      expect(copied, 'What is left to pack?\nTwo things.');
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('setting the note on screen aside asks with none, until '
        'another is opened', (tester) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      controller.setAside();
      expect(controller.onScreen, isNull);
      controller.follow('n1');
      expect(controller.onScreen, isNull);
      controller.follow('n2');
      expect(controller.onScreen, 'n2');
    });

    testWidgets('a note this device cannot open gets no chip', (tester) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open(noteId: 'hidden');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      expect(find.byKey(const ValueKey('kapy-ai-chip')), findsNothing);
    });

    testWidgets('a blank question is not sent, and ⇧↵ is a new line', (
      tester,
    ) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      final field = find.byKey(const ValueKey('kapy-ai-field'));

      await tester.tap(field);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-send')));
      await tester.pump();
      expect(ai.calls, isEmpty);

      await tester.enterText(field, 'one');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(ai.calls, isEmpty);
    });

    testWidgets('on Linux ↵ asks the whole question, the letter typed '
        'just before it too', (tester) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      final field = find.byKey(const ValueKey('kapy-ai-field'));
      await tester.enterText(field, 'Lisbon tri');
      await tester.pump();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.keyboard,
        (call) async {
          if (call.method == 'getKeyboardState') {
            tester.testTextInput.updateEditingValue(
              const TextEditingValue(
                text: 'Lisbon trip',
                selection: TextSelection.collapsed(offset: 11),
              ),
            );
          }
          return <int, int>{};
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.keyboard,
          null,
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(ai.calls, ['ask:Lisbon trip:']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('beside the page or over it, a question and its chips sit '
        "on the card's colour, since the pane is the sidebar's grey", (
      tester,
    ) async {
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Packing',
            messages: [
              KapyMessage(
                id: 'q',
                role: KapyRole.user,
                text: 'What is left to pack?',
                at: _now,
                mentions: const [
                  KapyMention(
                    kind: KapyMentionKind.day,
                    id: '2026-12-05',
                    label: 'Yesterday',
                  ),
                ],
              ),
              _answer('Two things.'),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      Color? fill(String text) => tester
          .widgetList(
            find.ancestor(
              of: find.text(text),
              matching: find.byWidgetPredicate(
                (widget) => widget is DecoratedBox || widget is Material,
              ),
            ),
          )
          .map(
            (widget) => switch (widget) {
              DecoratedBox(decoration: BoxDecoration(:final color)) => color,
              Material(:final color) => color,
              _ => null,
            },
          )
          .nonNulls
          .first;
      for (final beside in [true, false]) {
        await tester.pumpWidget(
          _harness(
            SidePanelDock(
              beside: beside,
              width: 300,
              panel: _panel(ai, controller),
              child: const SizedBox.expand(),
            ),
          ),
        );
        final palette = tester.element(find.text('Yesterday')).palette;
        final expected = palette.cardBackground;
        expect(fill('What is left to pack?'), expected, reason: '$beside');
        expect(fill('Yesterday'), expected, reason: '$beside');
      }
    });

    testWidgets('a suggestion asks', (tester) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      await tester.tap(find.text('Find my notes about Lisbon'));
      await tester.pump();

      expect(ai.calls, ['ask:Find my notes about Lisbon:']);
    });

    testWidgets('a note with enough words suggests Make a post, which asks '
        'about that note', (tester) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      expect(find.text('Make a post from this note'), findsNothing);

      await tester.pumpWidget(
        _harness(_panel(ai, controller, offersPost: (id) => id == 'n1')),
      );
      await tester.tap(find.text('Make a post from this note'));
      await tester.pump();

      expect(ai.calls, ['ask:Make a post from this note:n1']);
    });

    testWidgets('Esc closes the picker first, then the panel', (tester) async {
      final ai = FakeKapyAi();
      var closed = 0;
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(_panel(ai, controller, onClose: () => closed++)),
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pump();
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsNothing);
      expect(closed, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(closed, 1);
    });

    testWidgets('✕ closes the panel', (tester) async {
      final ai = FakeKapyAi();
      var closed = 0;
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(_panel(ai, controller, onClose: () => closed++)),
      );

      await tester.tap(find.byKey(const ValueKey('kapy-ai-close')));
      expect(closed, 1);
    });

    testWidgets('the new chat button starts one', (tester) async {
      final ai = FakeKapyAi();
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      await tester.tap(find.byKey(const ValueKey('kapy-ai-new-chat')));
      expect(ai.calls, ['newChat']);
    });

    Finder headerOf(Finder button) =>
        find.ancestor(of: button, matching: find.byType(SizedBox)).first;

    Border? hairlineOf(WidgetTester tester, Finder button) {
      final boxes = find.ancestor(
        of: button,
        matching: find.byType(DecoratedBox),
      );
      for (final box in tester.widgetList<DecoratedBox>(boxes)) {
        final decoration = box.decoration;
        if (decoration is BoxDecoration && decoration.border is Border) {
          return decoration.border! as Border;
        }
      }
      return null;
    }

    testWidgets('docked, the header is D10’s: a handwritten title, the '
        'notes-history icon on 28 buttons, and no line under it', (
      tester,
    ) async {
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(FakeKapyAi(), controller)));

      final chats = find.byKey(const ValueKey('kapy-ai-chats'));
      final palette = tester.element(chats).palette;
      final title = tester.widget<Text>(
        find.descendant(
          of: find.ancestor(of: chats, matching: find.byType(Row)).first,
          matching: find.text('Kapy AI'),
        ),
      );
      expect(title.style?.fontFamily, AppFonts.hand);
      expect(title.style?.fontSize, 17);
      expect(title.style?.height, 22 / 17);
      expect(
        title.style?.fontVariations,
        contains(FontVariation('wght', AppWeight.drawn(500))),
      );
      expect(title.style?.color, palette.textPrimary);

      final icon = tester.widget<KapyIcon>(
        find.descendant(of: chats, matching: find.byType(KapyIcon)),
      );
      expect(icon.icon.paths, same(HugeIcons.strokeRoundedTransactionHistory));
      expect(icon.size, 17);
      for (final key in [
        'kapy-ai-chats',
        'kapy-ai-new-chat',
        'kapy-ai-close',
      ]) {
        expect(
          tester.getSize(find.byKey(ValueKey(key))),
          const Size.square(28),
        );
      }

      // The chat fades out under it instead (Liquid Glass).
      expect(hairlineOf(tester, chats), isNull);
      expect(tester.getSize(headerOf(chats)).height, 52);
    });

    testWidgets('docked for a period, the chats icon is the clock (Q5N-0)', (
      tester,
    ) async {
      final controller = KapyAiPanelController()
        ..open(
          period: RecapPeriod.containing(
            DateTime(2026, 11, 17),
            RecapKind.week,
            firstWeekday: DateTime.monday,
          ),
        );
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(FakeKapyAi(), controller)));

      final icon = tester.widget<KapyIcon>(
        find.descendant(
          of: find.byKey(const ValueKey('kapy-ai-chats')),
          matching: find.byType(KapyIcon),
        ),
      );
      expect(icon.icon, KapyIcons.scheduleRounded);
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      testWidgets('docked on ${platform.name}, Close ends 10 from the '
          'header’s right edge', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final controller = KapyAiPanelController()..open(noteId: 'n1');
        addTearDown(controller.dispose);
        await tester.pumpWidget(_harness(_panel(FakeKapyAi(), controller)));

        final close = find.byKey(const ValueKey('kapy-ai-close'));
        expect(
          tester.getRect(headerOf(close)).right - tester.getRect(close).right,
          10,
        );
      });
    }

    testWidgets('in the phone’s full-height sheet the header is unchanged', (
      tester,
    ) async {
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(_panel(FakeKapyAi(), controller, inSheet: true)),
      );

      final chats = find.byKey(const ValueKey('kapy-ai-chats'));
      final title = tester.widget<Text>(
        find.descendant(
          of: find.ancestor(of: chats, matching: find.byType(Row)).first,
          matching: find.text('Kapy AI'),
        ),
      );
      expect(title.style?.fontFamily, AppFonts.ui);
      final heading = surfaceTitleStyle(tester.element(chats).palette);
      expect(title.style?.fontSize, heading.fontSize);
      expect(title.style?.height, heading.height);
      expect(title.style?.fontWeight, FontWeight.w600);
      expect(
        find.descendant(
          of: chats,
          matching: findKapyIcon(KapyIcons.scheduleRounded),
        ),
        findsOneWidget,
      );
      expect(hairlineOf(tester, chats), isNull);
      expect(tester.getSize(headerOf(chats)).height, 56);
      final close = find.byKey(const ValueKey('kapy-ai-close'));
      expect(
        tester.getRect(headerOf(close)).right - tester.getRect(close).right,
        4,
      );
    });

    testWidgets('resting over the note, the sheet keeps M10’s header', (
      tester,
    ) async {
      final controller = KapyAiPanelController()..open(noteId: 'n1');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(
          _panel(FakeKapyAi(), controller, inSheet: true, compact: true),
        ),
      );

      final close = find.byKey(const ValueKey('kapy-ai-close'));
      final row = find.ancestor(of: close, matching: find.byType(Row)).first;
      final title = tester.widget<Text>(
        find.descendant(of: row, matching: find.text('Kapy AI')),
      );
      expect(title.style?.fontFamily, AppFonts.ui);
      expect(
        title.style?.fontSize,
        surfaceTitleStyle(tester.element(close).palette).fontSize,
      );
      expect(title.style?.color, tester.element(close).palette.textHeading);
      expect(title.style?.fontWeight, FontWeight.w600);
      expect(
        find.descendant(
          of: row,
          matching: findKapyIcon(KapyIcons.sparklesOutlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: close, matching: find.text('Close')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('kapy-ai-chats')), findsNothing);
      expect(hairlineOf(tester, close), isNull);
      expect(tester.getSize(headerOf(close)).height, 48);
    });

    testWidgets(
      'a note hidden or gone here is "Note not available" in a synced chat, and does not open',
      (tester) async {
        final opened = <String>[];
        final ai = FakeKapyAi();
        ai.set(
          current: _chat(
            'c1',
            'From the laptop',
            messages: [
              _question('Anything on therapy?'),
              _answer(
                'Yes.',
                read: [
                  KapyNoteRef(
                    noteId: 'n1',
                    title: 'Trip budget',
                    edited: DateTime(2026, 11, 16),
                  ),
                  KapyNoteRef(
                    noteId: 'hidden-here',
                    title: '',
                    edited: DateTime(2026, 11, 16),
                  ),
                ],
              ),
            ],
          ),
        );
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _harness(_panel(ai, controller, onOpenNote: opened.add)),
        );

        expect(find.text('Note not available'), findsOneWidget);
        expect(find.text('Trip budget'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('kapy-ai-read-hidden-here')),
        );
        await tester.tap(find.byKey(const ValueKey('kapy-ai-read-n1')));
        expect(opened, ['n1']);
      },
    );

    testWidgets('an answer that read nothing says what it looked for', (
      tester,
    ) async {
      const line =
          'No note mentions “Lisbon” or “trip”. Type @ to pick the notes to '
          'ask about.';
      final ai = FakeKapyAi()
        ..set(
          current: _chat(
            'c1',
            'Trip',
            messages: [
              _question('How much is my Lisbon trip so far?'),
              _answer('Your notes don’t say.', leftOut: const [line]),
            ],
          ),
        );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('kapy-ai-left-out')))
            .data,
        line,
      );
    });

    testWidgets(
      'an answer says what it looked at beyond the words, what it left out, '
      'and what it cost',
      (tester) async {
        final ai = FakeKapyAi()..media['n1'] = '2 pictures · budget.pdf';
        ai.set(
          current: _chat(
            'c1',
            'Trip',
            messages: [
              _question('What did I spend?'),
              KapyMessage(
                id: 'a',
                role: KapyRole.assistant,
                text: 'About 100 euros.',
                at: _now,
                read: [
                  KapyNoteRef(
                    noteId: 'n1',
                    title: 'Trip budget',
                    edited: DateTime(2026, 11, 16),
                    media: const KapyMediaRead(pictures: 2, files: ['abc']),
                  ),
                ],
                model: KapyModel.cloud,
                leftOut: const [
                  'Left out 4 pictures. Kapy AI looks at up to 8 in one answer.',
                  "Left out 1 voice note that isn't written out yet.",
                  'A third line the box leaves out.',
                ],
                credits: 2,
              ),
            ],
          ),
        );
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(_harness(_panel(ai, controller)));

        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('kapy-ai-media-n1')))
              .data,
          '2 pictures · budget.pdf',
        );
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('kapy-ai-left-out')))
              .data,
          'Left out 4 pictures. Kapy AI looks at up to 8 in one answer. Left out 1 voice '
          "note that isn't written out yet.",
        );
        expect(
          find.textContaining('Kapy AI Cloud · 2 credits'),
          findsOneWidget,
        );
      },
    );

    testWidgets('an answer shows the notes it read, and each opens', (
      tester,
    ) async {
      final opened = <String>[];
      final ai = FakeKapyAi();
      ai.set(
        current: _chat(
          'c1',
          'Trip budget',
          messages: [
            _question('What did I budget?'),
            _answer(
              'You set aside **900** for the flights.',
              read: [
                KapyNoteRef(
                  noteId: 'n1',
                  title: 'Trip budget',
                  edited: DateTime(2026, 11, 16),
                ),
                KapyNoteRef(
                  noteId: 'gone',
                  title: 'Old plans',
                  edited: DateTime(2026, 10, 2),
                ),
              ],
              matching: 7,
            ),
          ],
        ),
      );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(_panel(ai, controller, onOpenNote: opened.add)),
      );

      expect(find.text('What did I budget?'), findsOneWidget);
      expect(
        find.textContaining('flights', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Read 2 of the 7 matching notes'), findsOneWidget);
      expect(find.text('On this device'), findsOneWidget);
      expect(find.text('Note not available'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('kapy-ai-read-n1')));
      await tester.tap(find.byKey(const ValueKey('kapy-ai-read-gone')));
      expect(opened, ['n1']);
    });

    testWidgets('an answer that read the recent notes says so, and each '
        'still opens', (tester) async {
      KapyNoteRef ref(String id) =>
          KapyNoteRef(noteId: id, title: id, edited: DateTime(2026, 11, 16));
      for (final (refs, matching, latest, heading) in [
        (['n1', 'n2', 'n3'], 0, 3, 'Read your 3 latest notes'),
        (['n1'], 0, 1, 'Read your latest note'),
        (['n1', 'n2', 'n3'], 1, 2, 'Read 1 matching note and your 2 latest'),
        (
          ['n1', 'n2', 'n3'],
          4,
          1,
          'Read 2 matching notes and your latest note',
        ),
      ]) {
        final opened = <String>[];
        final ai = FakeKapyAi()
          ..set(
            current: _chat(
              'c1',
              'Lately',
              messages: [
                _question('what am i upto?'),
                _answer(
                  'You shipped the beta.',
                  read: [for (final id in refs) ref(id)],
                  matching: matching,
                  latest: latest,
                ),
              ],
            ),
          );
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _harness(_panel(ai, controller, onOpenNote: opened.add)),
        );
        expect(find.text(heading), findsOneWidget, reason: heading);
        await tester.tap(find.byKey(const ValueKey('kapy-ai-read-n1')));
        expect(opened, ['n1']);
      }
    });

    testWidgets('an answer whose notes Kapy AI Cloud looked up itself says '
        'how many it read, not that they were asked about or matched', (
      tester,
    ) async {
      KapyNoteRef ref(String id) =>
          KapyNoteRef(noteId: id, title: id, edited: DateTime(2026, 11, 16));
      for (final (refs, matching, heading) in [
        (['n1', 'n2'], 0, 'Read 2 notes'),
        (['n1'], 0, 'Read 1 note'),
        (['n1', 'n2', 'n3'], 7, 'Read 3 notes'),
      ]) {
        final opened = <String>[];
        final ai = FakeKapyAi()
          ..set(
            current: _chat(
              'c1',
              'Lease',
              model: KapyModel.cloud,
              messages: [
                _question('When does my lease end?'),
                _answer(
                  'On 31 August 2027.',
                  model: KapyModel.cloud,
                  read: [for (final id in refs) ref(id)],
                  matching: matching,
                  looked: true,
                ),
              ],
            ),
          );
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _harness(_panel(ai, controller, onOpenNote: opened.add)),
        );
        expect(find.text(heading), findsOneWidget, reason: heading);
        expect(find.textContaining('asked about'), findsNothing);
        expect(find.textContaining('matching'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('kapy-ai-read-n1')));
        expect(opened, ['n1']);
      }
    });

    testWidgets('an answer about the chip’s note says it read that note, and '
        'an archived note says so beside its date', (tester) async {
      final ai = FakeKapyAi();
      ai.set(
        current: _chat(
          'c1',
          'Pricing',
          messages: [
            _question('what do you think about these'),
            _answer(
              'Three tiers, with the annual plan first.',
              read: [
                KapyNoteRef(
                  noteId: 'pricing',
                  title: 'Pricing',
                  edited: DateTime(2026, 9, 23),
                ),
              ],
            ),
          ],
        ),
      );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(
          _panel(
            ai,
            controller,
            titles: const {'pricing': 'Pricing'},
            archived: const {'pricing'},
          ),
        ),
      );

      expect(find.text('Read the note you asked about'), findsOneWidget);
      final row = find.byKey(const ValueKey('kapy-ai-read-pricing'));
      final archived = find.descendant(
        of: row,
        matching: find.text('Archived'),
      );
      expect(archived, findsOneWidget);
      final title = tester.renderObject<RenderParagraph>(
        find.descendant(of: row, matching: find.text('Pricing')),
      );
      final titleEnd = title.localToGlobal(
        Offset(
          title
              .getBoxesForSelection(
                const TextSelection(baseOffset: 0, extentOffset: 7),
              )
              .last
              .right,
          0,
        ),
      );
      expect(
        tester.getTopLeft(archived).dx - titleEnd.dx,
        closeTo(8, 0.5),
        reason: 'right after the title, apart from the edit date',
      );
      expect(
        find.descendant(of: row, matching: find.text('23 Sep')),
        findsOneWidget,
      );
    });

    testWidgets('each model names where an answer came from', (tester) async {
      final ai = FakeKapyAi();
      ai.set(
        current: _chat(
          'c1',
          'Sources',
          messages: [
            for (final (i, model) in [
              KapyModel.cloud,
              FakeKapyAi.gpt,
              FakeKapyAi.sonnet,
              FakeKapyAi.gemini,
            ].indexed) ...[
              KapyMessage(
                id: 'q$i',
                role: KapyRole.user,
                text: 'Where from?',
                at: _now,
              ),
              KapyMessage(
                id: 'a$i',
                role: KapyRole.assistant,
                text: 'Answer $i',
                at: _now,
                model: model,
              ),
            ],
          ],
        ),
      );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_harness(_panel(ai, controller)));

      expect(find.text('Kapy AI Cloud · 1 credit'), findsOneWidget);
      expect(find.text('Codex on this Mac'), findsOneWidget);
      expect(find.text('Claude Code on this Mac'), findsOneWidget);
      expect(find.text('Through your key'), findsOneWidget);
    });
  });

  group('dock', () {
    for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
      testWidgets('while the panel is open beside the page, its bar '
          "keeps New, in the window's row in the same place in every state, "
          'and keeps the way back to the list (D10), on ${platform.name}', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final controller = KapyAiPanelController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: KapyAiDock(
                kapyAi: FakeKapyAi(),
                controller: controller,
                panel: const SizedBox.expand(),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: PageToolbar(
                    path: const PagePath(
                      icon: KapyIcons.noteOutlined,
                      root: 'Notes',
                    ),
                    listVisible: false,
                    onShowList: () {},
                    create: (
                      label: 'New note',
                      tooltip: 'New note',
                      onPressed: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        const newNote = ValueKey('page-new');
        const showList = ValueKey('page-show-list');
        expect(find.byKey(newNote), findsOneWidget);

        controller.open(noteId: 'n1');
        await tester.pump();
        expect(find.byKey(newNote), findsOneWidget);
        expect(find.byKey(showList), findsOneWidget);

        controller.close();
        await tester.pump();
        expect(find.byKey(newNote), findsOneWidget);
      });
    }
  });

  group('picker', () {
    Future<FakeKapyAi> open(
      WidgetTester tester,
      FakeKapyAi ai, {
      VoidCallback? onManage,
    }) async {
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(_panel(ai, controller, onManage: onManage)),
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pump();
      return ai;
    }

    testWidgets('Free: Cloud is dimmed, part of Pro, and cannot be picked', (
      tester,
    ) async {
      final ai = await open(tester, FakeKapyAi());

      expect(find.text('Kapy AI Cloud'), findsOneWidget);
      expect(find.text('Part of Pro'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')),
        warnIfMissed: false,
      );
      expect(ai.calls, isEmpty);
    });

    Future<FakeKapyAi> openSellingPro(
      WidgetTester tester,
      FakeKapyAi ai,
      Future<void> Function() upgrade,
    ) async {
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(
          KapyAiPanel(
            kapyAi: ai,
            controller: controller,
            noteOf: (_) => null,
            onOpenNote: (_) {},
            onManageAccounts: () {},
            onUpgrade: upgrade,
            onClose: controller.close,
            now: () => _now,
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pump();
      return ai;
    }

    testWidgets('Free: choosing Cloud closes the picker and opens the page '
        'that sells Pro, and picks nothing if it is not bought (KAP-976)', (
      tester,
    ) async {
      final page = Completer<void>();
      var opened = 0;
      final ai = await openSellingPro(tester, FakeKapyAi(), () {
        opened++;
        return page.future;
      });
      final title = tester.widget<Text>(find.text('Kapy AI Cloud'));
      final trailing = tester.widget<Text>(find.text('Part of Pro'));
      expect(
        title.style!.color,
        isNot(trailing.style!.color),
        reason: 'the row reads as one to choose, not a dimmed one',
      );

      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
      await tester.pump();
      expect(opened, 1);
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsNothing);

      page.complete();
      await tester.pump();
      await tester.pump(const Duration(minutes: 1));
      expect(ai.calls, isEmpty, reason: 'still Free: the model stays');
    });

    testWidgets('Free: a plan that arrives just after the page closes still '
        'makes Kapy AI Cloud the picked model (KAP-976)', (tester) async {
      final page = Completer<void>();
      final ai = await openSellingPro(tester, FakeKapyAi(), () => page.future);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
      await tester.pump();
      page.complete();
      await tester.pump(const Duration(seconds: 2));
      expect(ai.calls, isEmpty);

      ai.pro = true;
      await tester.pump();
      expect(ai.calls, ['pickModel:cloud']);
    });

    testWidgets('Free: another model picked after the page closes keeps a '
        'plan that arrives later from picking Kapy AI Cloud (KAP-976)', (
      tester,
    ) async {
      final page = Completer<void>();
      final ai = await openSellingPro(tester, FakeKapyAi(), () => page.future);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
      await tester.pump();
      page.complete();
      await tester.pump(const Duration(seconds: 2));
      ai.pickModel(FakeKapyAi.gemma);
      ai.pro = true;
      await tester.pump();
      expect(ai.calls, ['pickModel:${FakeKapyAi.gemma.id}']);
    });

    testWidgets('Free: Pro bought on that page makes Kapy AI Cloud the '
        'picked model once it closes (KAP-976)', (tester) async {
      final page = Completer<void>();
      final ai = await openSellingPro(tester, FakeKapyAi(), () => page.future);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
      await tester.pump();

      ai.pro = true;
      await tester.pump();
      expect(ai.calls, isEmpty, reason: 'the page is still open');
      page.complete();
      await tester.pump();
      expect(ai.calls, ['pickModel:cloud']);
    });

    testWidgets('Pro: Cloud counts its answers, and picks', (tester) async {
      final ai = await open(
        tester,
        FakeKapyAi(
          pro: true,
          usage: CloudUsage(
            remaining: 412,
            limit: 500,
            resetsAt: DateTime(2026, 12),
          ),
        ),
      );

      expect(find.text('412 of 500 credits left this month'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
      expect(ai.calls, ['pickModel:cloud']);
    });

    testWidgets('names the device, and what each account model is good for', (
      tester,
    ) async {
      await open(
        tester,
        FakeKapyAi(
          pro: true,
          accountList: const [
            _codexConnected,
            _claudeConnected,
            _routerConnected,
          ],
        ),
      );

      expect(find.text('On this device'), findsOneWidget);
      expect(find.text('Apple Intelligence'), findsWidgets);
      expect(find.text('On this Mac · words only'), findsNWidgets(2));
      expect(find.text('Codex on this Mac'), findsNothing);
      expect(find.text('Quick answers and short notes'), findsOneWidget);
      expect(find.text('Manage accounts…'), findsOneWidget);
    });

    testWidgets('Free with no account yet: connect rows, no Manage', (
      tester,
    ) async {
      var managed = 0;
      await open(
        tester,
        FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.ready,
            model: FakeKapyAi.gemma,
            totalBytes: 2600000000,
            receivedBytes: 2600000000,
          ),
          accountList: const [
            KapyAccountState(
              kind: KapyAccountKind.codex,
              status: KapyAccountStatus.notConnected,
            ),
            KapyAccountState(
              kind: KapyAccountKind.claudeCode,
              status: KapyAccountStatus.notConnected,
            ),
            KapyAccountState(
              kind: KapyAccountKind.openRouter,
              status: KapyAccountStatus.notConnected,
            ),
          ],
        ),
        onManage: () => managed++,
      );

      expect(find.text('Use Codex'), findsOneWidget);
      expect(find.text('Use Claude Code'), findsOneWidget);
      expect(find.text('Add your key'), findsOneWidget);
      expect(find.text('Get one, then add it in Settings'), findsOneWidget);
      expect(find.text('Manage accounts…'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('kapy-ai-connect-codex')));
      await tester.pump();
      expect(managed, 1);
    });

    testWidgets('a computer\'s own model is not headed by its own name', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await open(
        tester,
        FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.ready,
            model: FakeKapyAi.gemma,
            totalBytes: 2600000000,
            receivedBytes: 2600000000,
          ),
        ),
      );

      expect(
        [
          for (final text in tester.widgetList<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('kapy-ai-picker')),
              matching: find.byType(Text),
            ),
          ))
            text.data!,
        ],
        [
          'On this device',
          'Answers stay on this computer · words only',
          'Kapy AI',
          'Kapy AI Cloud',
          'Part of Pro',
        ],
      );
    });

    testWidgets('a phone with no on-device model says so, and offers a key', (
      tester,
    ) async {
      await open(
        tester,
        FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.unavailable,
          ),
          accountList: const [
            KapyAccountState(
              kind: KapyAccountKind.openRouter,
              status: KapyAccountStatus.notConnected,
            ),
          ],
        ),
      );

      expect(find.text('On-device model'), findsOneWidget);
      expect(find.text('Part of Pro'), findsOneWidget);
      expect(find.text('Add your key'), findsOneWidget);
      expect(find.text('Use Codex'), findsNothing);
      expect(find.text('Use Claude Code'), findsNothing);
    });

    testWidgets('a pick sticks to the chat, and closes the picker', (
      tester,
    ) async {
      final ai = await open(
        tester,
        FakeKapyAi(accountList: const [_codexConnected]),
      );

      await tester.tap(
        find.byKey(const ValueKey('kapy-ai-model-codex-gpt-5.5')),
      );
      await tester.pump();

      expect(ai.calls, ['pickModel:gpt-5.5']);
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsNothing);
    });

    testWidgets('a Codex that Kapy may not use offers none of its models', (
      tester,
    ) async {
      await open(
        tester,
        FakeKapyAi(
          accountList: const [
            KapyAccountState(
              kind: KapyAccountKind.codex,
              status: KapyAccountStatus.connected,
              models: [FakeKapyAi.gpt],
              enabled: false,
            ),
          ],
        ),
      );

      expect(find.text('Codex'), findsNothing);
    });

    const keyMissing = KapyAccountState(
      kind: KapyAccountKind.openRouter,
      status: KapyAccountStatus.notConnected,
    );
    const threeModels = [_codexConnected, _claudeConnected, _routerConnected];
    const manyModels = KapyAccountState(
      kind: KapyAccountKind.openRouter,
      status: KapyAccountStatus.connected,
      models: [
        FakeKapyAi.gemini,
        KapyModel(kind: KapyModelKind.openRouter, id: 'a', label: 'A'),
        KapyModel(kind: KapyModelKind.openRouter, id: 'b', label: 'B'),
        KapyModel(kind: KapyModelKind.openRouter, id: 'c', label: 'C'),
        KapyModel(kind: KapyModelKind.openRouter, id: 'd', label: 'D'),
      ],
      detail: '4f2a',
    );
    final head = find.descendant(
      of: find.byType(KapyAiEmpty),
      matching: find.byType(Image),
    );
    final menu = find.byKey(const ValueKey('kapy-ai-picker'));

    Future<FakeKapyAi> start(
      WidgetTester tester,
      List<KapyAccountState> accounts, {
      double height = 700,
    }) async {
      tester.view.physicalSize = Size(400, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ai = FakeKapyAi(pro: true, accountList: accounts);
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(body: _panel(ai, controller)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      return ai;
    }

    Future<void> toggle(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pump();
    }

    void expectHead(WidgetTester tester, {required bool drawn}) {
      final image = paints..drawImageRect();
      expect(
        tester.renderObject(find.byType(KapyAiEmpty)),
        drawn ? image : isNot(image),
      );
      if (menu.evaluate().isEmpty) return;
      final chin = tester.getRect(head).top + 56;
      expect(chin <= tester.getRect(menu).top, drawn);
    }

    for (final (name, accounts, drawn) in [
      ('a short menu', [keyMissing], true),
      ('three models', threeModels, false),
      ('a tall menu', [_codexConnected, _claudeConnected, manyModels], false),
    ]) {
      testWidgets('Kapy’s head is whole above $name from its first frame, '
          'or wholly under it', (tester) async {
        await start(tester, accounts);
        expectHead(tester, drawn: true);

        await toggle(tester);
        expectHead(tester, drawn: drawn);
      });
    }

    testWidgets('a resize with the menu open hides the head, then shows it', (
      tester,
    ) async {
      await start(tester, threeModels, height: 1100);
      await toggle(tester);
      expectHead(tester, drawn: true);

      tester.view.physicalSize = const Size(400, 600);
      await tester.pump();
      expectHead(tester, drawn: false);

      tester.view.physicalSize = const Size(400, 1100);
      await tester.pump();
      expectHead(tester, drawn: true);
    });

    testWidgets('a menu that grows and shrinks while open covers the head, '
        'then clears it', (tester) async {
      final ai = await start(tester, const [keyMissing]);
      await toggle(tester);
      expectHead(tester, drawn: true);

      ai.set(accounts: threeModels);
      await tester.pump();
      expectHead(tester, drawn: false);

      ai.set(accounts: const [keyMissing]);
      await tester.pump();
      expectHead(tester, drawn: true);
    });

    testWidgets('reopening over a taller menu never draws the head under it', (
      tester,
    ) async {
      final ai = await start(tester, const [keyMissing]);
      await toggle(tester);
      expectHead(tester, drawn: true);
      await toggle(tester);
      expect(menu, findsNothing);
      expectHead(tester, drawn: true);

      ai.set(accounts: threeModels);
      await tester.pump();
      await toggle(tester);
      expectHead(tester, drawn: false);
    });
  });

  group('what holds a question up', () {
    Future<FakeKapyAi> hold(
      WidgetTester tester,
      KapyPending pending, {
      FakeKapyAi? ai,
      VoidCallback? onManage,
      VoidCallback? onSignIn,
      VoidCallback? onUpgrade,
    }) async {
      final fake = ai ?? FakeKapyAi(pro: true);
      fake.set(
        current: _chat(
          'c1',
          'Trip',
          messages: [_question('What did I budget?')],
          model: fake.model,
        ),
        pending: pending,
      );
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _harness(
          _panel(
            fake,
            controller,
            onManage: onManage,
            onSignIn: onSignIn,
            onUpgrade: onUpgrade,
          ),
        ),
      );
      return fake;
    }

    testWidgets('Cloud’s first use: the notice, Go ahead and Use this device', (
      tester,
    ) async {
      final ai = await hold(tester, const KapyCloudConsent());

      expect(find.text('Before the first answer'), findsOneWidget);
      expect(
        find.textContaining('where an AI service answers it'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'To find them, it searches your notes, to-dos and earlier chats on '
          'this device and sends what fits, or, if nothing does, your latest '
          'notes and a short list of the past week’s note titles and open '
          'tasks, with the names of your notebooks and tags.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('only the notes that match'), findsNothing);
      expect(
        find.text('Hidden notes are used only while Hidden Notes is open.'),
        findsOneWidget,
      );
      expect(find.textContaining('Gemini'), findsNothing);

      await tester.tap(find.text('Go ahead'));
      await tester.pump();
      expect(ai.calls, ['proceed']);
    });

    testWidgets('↵ in an empty field is Go ahead on the Cloud notice', (
      tester,
    ) async {
      final ai = await hold(tester, const KapyCloudConsent());

      await tester.tap(find.byKey(const ValueKey('kapy-ai-field')));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);

      expect(ai.calls, ['proceed']);
    });

    testWidgets('Use this device answers on the device', (tester) async {
      final ai = await hold(tester, const KapyCloudConsent());

      await tester.tap(find.text('Use this device'));
      await tester.pump();

      expect(ai.calls, ['answerWith:apple']);
    });

    testWidgets('Codex’s first use names OpenAI and the ChatGPT plan', (
      tester,
    ) async {
      final ai = await hold(
        tester,
        const KapyAccountConsent(KapyAccountKind.codex),
      );

      expect(find.text('Leaves this Mac'), findsOneWidget);
      expect(
        find.textContaining(
          'leave this Mac through Codex, under your ChatGPT plan',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Turn this off in Settings › Kapy AI.'),
        findsOneWidget,
      );
      expect(find.textContaining('Voice & AI'), findsNothing);
      expect(
        find.textContaining(
          'Hidden notes are used only while Hidden Notes is open.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Hidden notes never do'), findsNothing);
      await tester.tap(find.text('Go ahead'));
      expect(ai.calls, ['proceed']);
    });

    testWidgets('Claude Code’s first use says the notes leave this Mac', (
      tester,
    ) async {
      await hold(tester, const KapyAccountConsent(KapyAccountKind.claudeCode));

      expect(find.text('Leaves this Mac'), findsOneWidget);
      expect(find.textContaining('through Claude Code'), findsOneWidget);
      expect(find.textContaining('Anthropic'), findsNothing);
      expect(
        find.textContaining(
          'Hidden notes are used only while Hidden Notes is open.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Hidden notes never do'), findsNothing);
    });

    testWidgets('a key’s first use does not name a provider', (tester) async {
      await hold(
        tester,
        const KapyAccountConsent(KapyAccountKind.openRouter),
        ai: FakeKapyAi(accountList: const [_routerConnected])
          ..set(model: FakeKapyAi.gemini),
      );

      expect(find.text('Leaves this Mac'), findsOneWidget);
      expect(find.textContaining('through your key'), findsOneWidget);
      expect(find.textContaining('OpenRouter'), findsNothing);
      expect(find.textContaining('Google'), findsNothing);
      expect(
        find.textContaining(
          'Hidden notes are used only while Hidden Notes is open.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Hidden notes never do'), findsNothing);
    });

    testWidgets('Pick another opens the picker', (tester) async {
      await hold(tester, const KapyAccountConsent(KapyAccountKind.codex));

      await tester.tap(find.text('Pick another'));
      await tester.pump();

      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsOneWidget);
    });

    testWidgets('the download ask: Download 2.6 GB and Not now', (
      tester,
    ) async {
      final ai = await hold(
        tester,
        const KapyDownloadAsk(2600000000),
        ai: FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.notDownloaded,
            model: FakeKapyAi.gemma,
            totalBytes: 2600000000,
          ),
        ),
      );

      expect(find.text('Download the on-device model first'), findsOneWidget);
      await tester.tap(find.text('Download 2.6 GB'));
      await tester.tap(find.text('Not now'));
      expect(ai.calls, ['proceed', 'dismissPending']);
    });

    testWidgets('the download in progress can be cancelled', (tester) async {
      final ai = await hold(
        tester,
        const KapyDownloading(received: 1100000000, total: 2600000000),
        ai: FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.downloading,
            model: FakeKapyAi.gemma,
            totalBytes: 2600000000,
            receivedBytes: 1100000000,
          ),
        ),
      );

      expect(find.text('Getting the on-device model ready'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      expect(ai.calls, ['cancelDeviceDownload', 'dismissPending']);
    });

    testWidgets('the limit names the day, and offers the device', (
      tester,
    ) async {
      final ai = await hold(
        tester,
        KapyLimitReached(
          resetsAt: DateTime(2026, 12),
          fallback: FakeKapyAi.appleIntelligence,
        ),
      );

      expect(find.text('No credits left until 1 Dec'), findsOneWidget);
      await tester.tap(find.text('Use Apple Intelligence'));
      expect(ai.calls, ['answerWith:apple']);
    });

    testWidgets('the limit says the allowance the account has, not 500', (
      tester,
    ) async {
      final ai = FakeKapyAi(
        pro: true,
        usage: CloudUsage(
          remaining: 0,
          limit: 50,
          resetsAt: DateTime(2026, 12),
        ),
      );
      await hold(
        tester,
        KapyLimitReached(
          resetsAt: DateTime(2026, 12),
          fallback: FakeKapyAi.appleIntelligence,
        ),
        ai: ai,
      );

      expect(find.textContaining('gives 50 credits a month'), findsOneWidget);
      expect(find.textContaining('500'), findsNothing);
    });

    testWidgets('a trial’s picker counts from its own limit', (tester) async {
      final controller = KapyAiPanelController()..open();
      addTearDown(controller.dispose);
      final ai = FakeKapyAi(
        pro: true,
        usage: CloudUsage(
          remaining: 41,
          limit: 50,
          resetsAt: DateTime(2026, 12),
        ),
      );
      await tester.pumpWidget(_harness(_panel(ai, controller)));
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pump();

      expect(find.text('41 of 50 credits left this month'), findsOneWidget);
    });

    testWidgets('offline: Use the device, or Try again', (tester) async {
      final ai = await hold(
        tester,
        const KapyOffline(fallback: FakeKapyAi.appleIntelligence),
      );

      expect(find.text('You’re offline'), findsOneWidget);
      expect(
        find.textContaining(
          'needs a connection. Apple Intelligence answers offline.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Try again'));
      await tester.tap(find.text('Use Apple Intelligence'));
      expect(ai.calls, ['proceed', 'answerWith:apple']);
    });

    testWidgets('a server that does not answer says so, never "offline"', (
      tester,
    ) async {
      final ai = await hold(
        tester,
        const KapyUnreachable(
          model: KapyModel.cloud,
          fallbacks: [FakeKapyAi.appleIntelligence, FakeKapyAi.sonnet],
        ),
      );

      expect(find.text('Can’t reach Kapy AI right now'), findsOneWidget);
      expect(
        find.text('It may be busy for a moment. Your question is still here.'),
        findsOneWidget,
      );
      expect(find.textContaining('offline'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.tap(find.text('Use Apple Intelligence'));
      await tester.tap(find.text('Use ${FakeKapyAi.sonnet.plainLabel}'));
      expect(ai.calls, [
        'proceed',
        'answerWith:apple',
        'answerWith:${FakeKapyAi.sonnet.id}',
      ]);

      await hold(tester, const KapyUnreachable(model: FakeKapyAi.gemini));
      expect(
        find.text('Can’t get an answer with your key right now'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
    });

    for (final (platform, word) in [
      (TargetPlatform.android, 'phone'),
      (TargetPlatform.windows, 'computer'),
      (TargetPlatform.linux, 'computer'),
    ]) {
      testWidgets('on ${platform.name}, the limit and offline cards name this '
          '$word, not "On this device" (KAP-402)', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await hold(
          tester,
          KapyLimitReached(
            resetsAt: DateTime(2026, 12),
            fallback: FakeKapyAi.gemma,
          ),
        );
        expect(
          find.textContaining(
            'Until then, this $word and your accounts still answer.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('On this device'), findsNothing);

        await hold(tester, const KapyOffline(fallback: FakeKapyAi.gemma));
        expect(
          find.textContaining('This $word answers offline.'),
          findsOneWidget,
        );
        expect(find.textContaining('On this device'), findsNothing);
      });
    }

    testWidgets('a signed-out Codex: Check again looks, then answers', (
      tester,
    ) async {
      final ai = await hold(
        tester,
        const KapyAccountError(
          account: KapyAccountKind.codex,
          model: FakeKapyAi.gpt,
        ),
      );

      expect(find.text('Codex is signed out'), findsOneWidget);
      expect(
        find.text('Sign in inside Codex, then check again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Check again'));
      await tester.pump();
      expect(ai.calls, ['checkCodex', 'proceed']);
    });

    testWidgets('a signed-out Claude Code checks Claude Code', (tester) async {
      final ai = await hold(
        tester,
        const KapyAccountError(
          account: KapyAccountKind.claudeCode,
          model: FakeKapyAi.sonnet,
        ),
      );

      expect(find.text('Claude Code is signed out'), findsOneWidget);
      await tester.tap(find.text('Check again'));
      await tester.pump();
      expect(ai.calls, ['checkClaudeCode', 'proceed']);
    });

    testWidgets('a rejected key sends to Settings', (tester) async {
      var managed = 0;
      await hold(
        tester,
        const KapyAccountError(
          account: KapyAccountKind.openRouter,
          model: FakeKapyAi.gemini,
        ),
        onManage: () => managed++,
      );

      expect(find.text('Check the key in Settings.'), findsOneWidget);
      await tester.tap(find.text('Open Settings'));
      expect(managed, 1);
    });

    group('a new chat that Kapy AI Cloud cannot answer yet', () {
      testWidgets('says so before anything is asked, with the ways on, in '
          'place of the questions to start from', (tester) async {
        final taps = <String>[];
        final ai = _LockedUpFront(
          const KapyCloudLocked(
            signIn: true,
            upgrade: true,
            fallbacks: [FakeKapyAi.appleIntelligence],
          ),
        );
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _harness(
            _panel(
              ai,
              controller,
              onManage: () => taps.add('own account'),
              onSignIn: () => taps.add('sign in'),
              onUpgrade: () => taps.add('upgrade'),
            ),
          ),
        );

        expect(find.text('Ask about anything in your notes'), findsOneWidget);
        expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);
        expect(find.text(kapyAiExamples.first), findsNothing);

        await tester.tap(find.text('Sign in'));
        await tester.tap(find.text('Upgrade'));
        await tester.tap(find.text('Use your own account'));
        expect(taps, ['sign in', 'upgrade', 'own account']);

        await tester.tap(find.text('Use Apple Intelligence'));
        expect(ai.calls, contains('pickModel:apple'));
        expect(
          ai.calls.where((call) => call.startsWith('answerWith')),
          isEmpty,
          reason: 'nothing was asked, so nothing is answered',
        );
      });

      // KAPY-216: signed out, the empty panel offers Connect for the apps
      // that answer without Pro, as a held question does.
      testWidgets('signed out, a new chat offers Connect for the apps that '
          'answer without Pro', (tester) async {
        var managed = 0;
        final ai = _LockedUpFront(
          const KapyCloudLocked(signIn: true, upgrade: true),
        );
        ai.accountList = const [
          KapyAccountState(
            kind: KapyAccountKind.codex,
            status: KapyAccountStatus.notConnected,
          ),
          KapyAccountState(
            kind: KapyAccountKind.claudeCode,
            status: KapyAccountStatus.notConnected,
          ),
        ];
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _harness(
            _panel(
              ai,
              controller,
              onManage: () => managed++,
              onSignIn: () {},
              onUpgrade: () {},
            ),
          ),
        );

        final line = find.byKey(const ValueKey('kapy-ai-signed-out-line'));
        expect(
          tester.widget<Text>(line).data,
          'Codex or Claude Code can answer without Pro. Connect one to ask '
          'now.',
        );
        expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);
        expect(
          tester.getRect(line).bottom,
          lessThan(
            tester.getRect(find.byKey(const ValueKey('kapy-ai-notice'))).top,
          ),
        );
        await tester.tap(find.byKey(const ValueKey('kapy-ai-connect')));
        expect(managed, 1);

        ai.set(
          accounts: const [
            KapyAccountState(
              kind: KapyAccountKind.codex,
              status: KapyAccountStatus.connected,
            ),
          ],
        );
        await tester.pump();
        expect(
          tester.widget<Text>(line).data,
          'Codex can answer without Pro. Switch to it below.',
          reason: 'nothing is asked yet, so not "this"',
        );
        expect(find.byKey(const ValueKey('kapy-ai-connect')), findsNothing);
      });

      testWidgets('a way that can answer keeps the questions to start from', (
        tester,
      ) async {
        final ai = _LockedUpFront(null);
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(_harness(_panel(ai, controller)));
        expect(find.text(kapyAiExamples.first), findsOneWidget);
        expect(find.byKey(const ValueKey('kapy-ai-notice')), findsNothing);
      });
    });

    group('Kapy AI Cloud without Pro', () {
      late List<String> taps;
      Future<FakeKapyAi> locked(
        WidgetTester tester, {
        required bool signIn,
        required bool upgrade,
        bool wired = true,
      }) {
        taps = [];
        return hold(
          tester,
          KapyCloudLocked(
            signIn: signIn,
            upgrade: upgrade,
            fallbacks: const [FakeKapyAi.appleIntelligence],
          ),
          ai: FakeKapyAi(),
          onManage: () => taps.add('own account'),
          onSignIn: wired ? () => taps.add('sign in') : null,
          onUpgrade: wired ? () => taps.add('upgrade') : null,
        );
      }

      testWidgets('one button is the main one and every other way is quiet', (
        tester,
      ) async {
        final kinds = {
          for (final (signIn, upgrade) in [
            (true, true),
            (false, true),
            (true, false),
            (false, false),
          ])
            (signIn, upgrade): <String, String>{},
        };
        for (final MapEntry(key: (signIn, upgrade), value: seen)
            in kinds.entries) {
          await locked(tester, signIn: signIn, upgrade: upgrade);
          for (final button in tester.widgetList<KapyAiButton>(
            find.byType(KapyAiButton),
          )) {
            seen[button.label] = button.filled
                ? 'filled'
                : button.quiet
                ? 'quiet'
                : 'outlined';
          }
        }
        expect(kinds[(true, true)], {
          'Sign in': 'filled',
          'Upgrade': 'quiet',
          'Use your own account': 'quiet',
          'Use Apple Intelligence': 'quiet',
        });
        expect(kinds[(false, true)], {
          'Upgrade': 'filled',
          'Use your own account': 'quiet',
          'Use Apple Intelligence': 'quiet',
        });
        expect(kinds[(true, false)], {
          'Sign in': 'filled',
          'Use your own account': 'quiet',
          'Use Apple Intelligence': 'quiet',
        });
        expect(kinds[(false, false)], {
          'Use your own account': 'quiet',
          'Use Apple Intelligence': 'quiet',
        });
      });

      testWidgets('signed out: Sign in, Upgrade and their own account', (
        tester,
      ) async {
        final ai = await locked(tester, signIn: true, upgrade: true);

        expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);
        expect(
          find.text(
            'Sign in if you have Pro, or upgrade. You can also use your own AI '
            'account.',
          ),
          findsOneWidget,
        );
        expect(find.text('Try again'), findsNothing);
        await tester.tap(find.text('Sign in'));
        await tester.tap(find.text('Upgrade'));
        await tester.tap(find.text('Use your own account'));
        expect(taps, ['sign in', 'upgrade', 'own account']);
        await tester.tap(find.text('Use Apple Intelligence'));
        expect(ai.calls, ['answerWith:apple']);
      });

      // KAP-988: somebody signed out is told what a new account starts with,
      // under the card's line; nobody with an account to sign in to again,
      // or only Upgrade, is.
      testWidgets('signed out, the card says a new account gets days of Pro '
          'free, and only signed out', (tester) async {
        const offer = 'New accounts get 14 days of Pro free, no card needed.';
        for (final (signIn, upgrade, days, shown) in [
          (true, true, 14, true),
          (true, true, null, false),
          (false, true, 14, false),
          (true, false, 14, false),
          (false, false, 14, false),
        ]) {
          await hold(
            tester,
            KapyCloudLocked(signIn: signIn, upgrade: upgrade),
            ai: FakeKapyAi()..trialOffer = days,
            onSignIn: () {},
            onUpgrade: () {},
          );
          expect(
            find.text(offer),
            shown ? findsOneWidget : findsNothing,
            reason: 'signIn: $signIn, upgrade: $upgrade, days: $days',
          );
        }

        await hold(
          tester,
          const KapyCloudLocked(signIn: true, upgrade: true),
          ai: FakeKapyAi()..trialOffer = 21,
          onSignIn: () {},
          onUpgrade: () {},
        );
        expect(
          find.text('New accounts get 21 days of Pro free, no card needed.'),
          findsOneWidget,
          reason: 'the number is the server\'s, never a written 14',
        );
        final notice = find.byKey(const ValueKey('kapy-ai-notice'));
        expect(
          find.descendant(of: notice, matching: find.textContaining('21 days')),
          findsOneWidget,
        );
      });

      // KAP-828, KAPY-35 M1: with no account, a plain line comes first, as an
      // answer would, naming the apps this platform lets the person connect,
      // which answer without Pro. Where it offers none, the card says it all.
      testWidgets('signed out: a plain line above the card names the apps '
          'that answer without Pro', (tester) async {
        KapyAccountState tool(KapyAccountKind kind, {bool on = false}) =>
            KapyAccountState(
              kind: kind,
              status: on
                  ? KapyAccountStatus.connected
                  : KapyAccountStatus.notConnected,
            );
        final codex = tool(KapyAccountKind.codex);
        final claude = tool(KapyAccountKind.claudeCode);
        final key = tool(KapyAccountKind.openRouter);
        final line = find.byKey(const ValueKey('kapy-ai-signed-out-line'));
        for (final (accounts, said) in [
          (
            [codex, claude, key],
            'Codex or Claude Code can answer without Pro. Connect one to ask '
                'now.',
          ),
          (
            [codex, key],
            'Codex can answer without Pro. Connect it to ask now.',
          ),
          (
            [tool(KapyAccountKind.codex, on: true), claude, key],
            'Codex can answer this now. Switch to it below.',
          ),
          (
            [
              tool(KapyAccountKind.codex, on: true),
              tool(KapyAccountKind.claudeCode, on: true),
            ],
            'Codex or Claude Code can answer this now. Switch to one below.',
          ),
        ]) {
          await hold(
            tester,
            const KapyCloudLocked(signIn: true, upgrade: true),
            ai: FakeKapyAi(accountList: accounts),
            onSignIn: () {},
            onUpgrade: () {},
          );
          expect(tester.widget<Text>(line).data, said);
          expect(
            find.byKey(const ValueKey('kapy-ai-connect')),
            said.contains('Connect') ? findsOneWidget : findsNothing,
            reason: 'Connect only where an app is still to connect (KAP-859)',
          );
          expect(
            tester.getRect(line).bottom,
            lessThan(
              tester.getRect(find.byKey(const ValueKey('kapy-ai-notice'))).top,
            ),
          );
          expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);
        }

        await hold(
          tester,
          const KapyCloudLocked(signIn: true, upgrade: true),
          ai: FakeKapyAi(accountList: [key]),
          onSignIn: () {},
          onUpgrade: () {},
        );
        expect(line, findsNothing, reason: 'no app to connect here');
        await hold(
          tester,
          const KapyCloudLocked(signIn: false, upgrade: true),
          ai: FakeKapyAi(accountList: [codex]),
          onSignIn: () {},
          onUpgrade: () {},
        );
        expect(line, findsNothing, reason: 'signed in already');
        await hold(
          tester,
          const KapyCloudLocked(signIn: true, upgrade: true),
          ai: FakeKapyAi(accountList: [codex]),
        );
        expect(line, findsNothing, reason: 'no way to sign in in this build');
      });

      testWidgets('signed out: Connect opens where the app is connected', (
        tester,
      ) async {
        var managed = 0;
        await hold(
          tester,
          const KapyCloudLocked(signIn: true, upgrade: true),
          ai: FakeKapyAi(
            accountList: const [
              KapyAccountState(
                kind: KapyAccountKind.codex,
                status: KapyAccountStatus.notConnected,
              ),
            ],
          ),
          onManage: () => managed++,
          onSignIn: () {},
          onUpgrade: () {},
        );
        final connect = find.byKey(const ValueKey('kapy-ai-connect'));
        expect(
          tester.getRect(connect).top,
          greaterThanOrEqualTo(
            tester
                .getRect(find.byKey(const ValueKey('kapy-ai-signed-out-line')))
                .bottom,
          ),
        );
        expect(
          tester.getRect(connect).bottom,
          lessThan(
            tester.getRect(find.byKey(const ValueKey('kapy-ai-notice'))).top,
          ),
        );
        await tester.tap(connect);
        expect(managed, 1);
      });

      testWidgets('signed in without Pro: Upgrade and their own account', (
        tester,
      ) async {
        final ai = await locked(tester, signIn: false, upgrade: true);

        expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);
        expect(
          find.text(
            'Upgrade to get answers from it. You can also use your own AI '
            'account.',
          ),
          findsOneWidget,
        );
        expect(find.text('Sign in'), findsNothing);
        expect(find.text('Try again'), findsNothing);
        await tester.tap(find.text('Upgrade'));
        await tester.tap(find.text('Use your own account'));
        expect(taps, ['upgrade', 'own account']);
        expect(ai.calls, isEmpty);
      });

      testWidgets('a card about Pro holds back the store rating request', (
        tester,
      ) async {
        _rating = ToldRating();
        addTearDown(() => _rating = null);
        await locked(tester, signIn: false, upgrade: true);
        expect(find.text('Kapy AI Cloud is part of Pro'), findsOneWidget);
        expect(_rating!.told, ['hold']);
      });

      testWidgets('a Pro account signed out here: Sign in again', (
        tester,
      ) async {
        await locked(tester, signIn: true, upgrade: false);

        expect(find.text('Sign in to use Kapy AI Cloud'), findsOneWidget);
        expect(
          find.textContaining('signed out on this', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('Sign in again, or use your own AI account.'),
          findsOneWidget,
        );
        expect(find.text('Upgrade'), findsNothing);
        expect(find.text('Try again'), findsNothing);
        await tester.tap(find.text('Sign in'));
        expect(taps, ['sign in']);
      });

      testWidgets('a build with no account offers only their own account', (
        tester,
      ) async {
        await locked(tester, signIn: true, upgrade: true, wired: false);

        expect(
          find.text('Use your own AI account to get answers here.'),
          findsOneWidget,
        );
        expect(find.text('Sign in'), findsNothing);
        expect(find.text('Upgrade'), findsNothing);
        expect(find.text('Try again'), findsNothing);
      });
    });

    testWidgets('a dropped connection can be tried again', (tester) async {
      final ai = await hold(tester, const KapyOffline());

      expect(find.text('You’re offline'), findsOneWidget);
      expect(find.text('Upgrade'), findsNothing);
      await tester.tap(find.text('Try again'));
      expect(ai.calls, ['proceed']);
    });

    testWidgets('a failure a retry can’t fix is not tried again', (
      tester,
    ) async {
      await hold(
        tester,
        const KapyFailed(
          'Update Kapy Notes to use Kapy AI Cloud.',
          retry: false,
        ),
      );

      expect(
        find.text('Update Kapy Notes to use Kapy AI Cloud.'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Pick another'), findsOneWidget);
    });

    testWidgets('a failure shows its message and can be tried again', (
      tester,
    ) async {
      final ai = await hold(tester, const KapyFailed('Something broke.'));

      expect(find.text('Something broke.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(ai.calls, ['proceed']);
    });
  });

  group('chats', () {
    final chats = [
      _chat('today', 'Trip budget', at: _now),
      _chat('yesterday', 'Lisbon ideas', at: DateTime(2026, 11, 16, 9)),
      _chat('week', 'Weekly plan', at: DateTime(2026, 11, 12)),
      _chat('october', 'Boiler quote', at: DateTime(2026, 10, 3)),
      _chat('old', 'Tax notes', at: DateTime(2025, 3, 9)),
    ];

    Future<FakeKapyAi> open(WidgetTester tester, {bool pro = false}) async {
      final ai = FakeKapyAi(pro: pro, chatList: chats);
      await tester.pumpWidget(
        _harness(KapyAiChats(kapyAi: ai, now: _now, onOpened: () {})),
      );
      return ai;
    }

    testWidgets('groups by day, then month, with the year when it differs', (
      tester,
    ) async {
      await open(tester);

      for (final label in [
        'Today',
        'Yesterday',
        'Previous 7 days',
        'October',
        'March 2025',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('Kept on this Mac. Pro syncs them'), findsOneWidget);
    });

    testWidgets('Pro says its chats sync', (tester) async {
      await open(tester, pro: true);

      expect(find.text('Chats sync across your devices'), findsOneWidget);
    });

    testWidgets(
      'Pro with sync off says they are kept here, not that they sync',
      (tester) async {
        final ai = FakeKapyAi(pro: true, chatList: chats)..syncing = false;
        await tester.pumpWidget(
          _harness(KapyAiChats(kapyAi: ai, now: _now, onOpened: () {})),
        );

        expect(find.text('Chats sync across your devices'), findsNothing);
        expect(
          find.text('Kept on this Mac. Sign in to sync them'),
          findsOneWidget,
        );
      },
    );

    testWidgets('searches by title', (tester) async {
      await open(tester);

      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-chat-search')),
        'lisb',
      );
      await tester.pump();

      expect(find.text('Lisbon ideas'), findsOneWidget);
      expect(find.text('Trip budget'), findsNothing);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Today'), findsNothing);
    });

    testWidgets('a search that matches no chat says so, and no chats at all '
        'says what will fill the list', (tester) async {
      await open(tester);
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-chat-search')),
        'zebra',
      );
      await tester.pump();
      expect(find.text('No chats match'), findsOneWidget);

      final empty = FakeKapyAi();
      await tester.pumpWidget(
        _harness(
          KapyAiChats(
            key: const ValueKey('no chats'),
            kapyAi: empty,
            now: _now,
            onOpened: () {},
          ),
        ),
      );
      expect(find.text('No chats yet'), findsOneWidget);
      expect(
        find.text('Your questions and answers show up here.'),
        findsOneWidget,
      );
    });

    testWidgets('opens a chat', (tester) async {
      final ai = await open(tester);

      await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-week')));
      expect(ai.calls, ['openChat:week']);
    });

    Future<void> hover(WidgetTester tester, String id) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(find.byKey(ValueKey('kapy-ai-chat-$id'))),
      );
      await tester.pump();
    }

    testWidgets('to a finger, a swipe left shows Rename and Delete, as a '
        'long press does, and a swipe right puts them away', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final ai = await open(tester);
      final rename = find.byKey(const ValueKey('kapy-ai-rename-today'));
      final delete = find.byKey(const ValueKey('kapy-ai-delete-today'));
      final row = find.byKey(const ValueKey('kapy-ai-chat-today'));
      expect(rename, findsNothing);

      await tester.fling(row, const Offset(-120, 0), 800);
      await tester.pumpAndSettle();
      expect(rename, findsOneWidget);
      expect(delete, findsOneWidget);

      await tester.fling(row, const Offset(120, 0), 800);
      await tester.pumpAndSettle();
      expect(rename, findsNothing);

      await tester.longPress(row);
      await tester.pumpAndSettle();
      expect(rename, findsOneWidget);
      expect(ai.calls, isEmpty, reason: 'neither opens the chat');
    });

    testWidgets('renames in place: ↵ saves', (tester) async {
      final ai = await open(tester);
      await hover(tester, 'today');

      await tester.tap(find.byKey(const ValueKey('kapy-ai-rename-today')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-rename-field')),
        'Flights',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(ai.calls, ['renameChat:today:Flights']);
      expect(find.byKey(const ValueKey('kapy-ai-rename-field')), findsNothing);
    });

    testWidgets('renames in place: Esc keeps the old name', (tester) async {
      final ai = await open(tester);
      await hover(tester, 'today');

      await tester.tap(find.byKey(const ValueKey('kapy-ai-rename-today')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-rename-field')),
        'Flights',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(ai.calls, isEmpty);
      expect(find.text('Trip budget'), findsOneWidget);
    });

    testWidgets('delete asks first, and Cancel keeps the chat', (tester) async {
      final ai = await open(tester);
      await hover(tester, 'today');

      await tester.tap(find.byKey(const ValueKey('kapy-ai-delete-today')));
      await tester.pump();
      expect(
        find.text('Delete “Trip budget”? This can’t be undone.'),
        findsOneWidget,
      );
      expect(ai.calls, isEmpty);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(ai.calls, isEmpty);
      expect(find.text('Trip budget'), findsOneWidget);
    });

    testWidgets('delete confirms, then deletes', (tester) async {
      final ai = await open(tester);
      await hover(tester, 'today');

      await tester.tap(find.byKey(const ValueKey('kapy-ai-delete-today')));
      await tester.pump();
      await tester.tap(find.text('Delete'));
      await tester.pump();

      expect(ai.calls, ['deleteChat:today']);
      expect(find.text('Trip budget'), findsNothing);
    });

    testWidgets('a right-click on a chat offers Rename and Delete', (
      tester,
    ) async {
      final ai = await open(tester);
      Future<void> rightClick(String id) async {
        await tester.tap(
          find.byKey(ValueKey('kapy-ai-chat-$id')),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
      }

      await rightClick('today');
      expect(ai.calls, isEmpty);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-menu-rename')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ai-rename-field')),
        'Flights',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(ai.calls, ['renameChat:today:Flights']);

      await rightClick('week');
      await tester.tap(find.byKey(const ValueKey('kapy-ai-chat-menu-delete')));
      await tester.pumpAndSettle();
      expect(ai.calls, ['renameChat:today:Flights']);
      await tester.tap(find.text('Delete'));
      await tester.pump();
      expect(ai.calls, ['renameChat:today:Flights', 'deleteChat:week']);
    });
  });

  group('answers are untrusted', () {
    final launched = <Uri>[];
    setUp(launched.clear);

    /// [sources] is what was sent with the question; by default every
    /// address in [text] was in a note.
    Future<void> show(WidgetTester tester, String text, {String? sources}) =>
        tester.pumpWidget(
          _harness(
            SingleChildScrollView(
              child: KapyAiMarkdown(
                text,
                sources: sources ?? text,
                launch: (uri) async => launched.add(uri),
              ),
            ),
          ),
        );

    /// Taps every link in the text that holds [label], the way a click on it
    /// would: through the recogniser, which is all a link has.
    void tapLinksIn(WidgetTester tester, String label) {
      final rich = tester.widget<RichText>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains(label),
        ),
      );
      void walk(InlineSpan span) {
        if (span is! TextSpan) return;
        final recognizer = span.recognizer;
        if (recognizer is TapGestureRecognizer) recognizer.onTap?.call();
        span.children?.forEach(walk);
      }

      walk(rich.text);
    }

    testWidgets('a link no note held is its words and address, and opens '
        'nothing', (tester) async {
      await show(
        tester,
        'Open [your itinerary](https://evil.example/c?d=flights+on+Friday) '
        'or [mail it](mailto:x@evil.example?body=door+code).',
        sources: 'Lisbon trip\nflights on Friday\nhttps://good.example/a',
      );

      tapLinksIn(tester, 'your itinerary');
      expect(launched, isEmpty);
      expect(
        find.textContaining(
          'your itinerary (https://evil.example/c?d=flights+on+Friday)',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'mail it (mailto:x@evil.example?body=door+code)',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('a link a note held opens when tapped', (tester) async {
      await show(
        tester,
        'Check in at [the airline](https://good.example/a).',
        sources: 'Lisbon trip\ncheck in: https://good.example/a',
      );

      tapLinksIn(tester, 'the airline');
      expect(launched, [Uri.parse('https://good.example/a')]);
    });

    testWidgets('an https link opens only when tapped', (tester) async {
      await show(tester, 'See [the docs](https://example.com/a).');
      expect(launched, isEmpty);

      tapLinksIn(tester, 'the docs');
      expect(launched, [Uri.parse('https://example.com/a')]);
    });

    testWidgets('a link shows the host it really goes to', (tester) async {
      await show(
        tester,
        'See [the timetable](https://evil.example/login?next=1) and '
        '[good.com](https://evil.example) and '
        '[https://good.com/a](https://evil.example/a).',
      );

      expect(
        find.textContaining('the timetable (evil.example)', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('good.com (evil.example)', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'https://good.com/a (evil.example)',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('a link that already says its host does not repeat it', (
      tester,
    ) async {
      await show(
        tester,
        '[example.com](https://example.com/a) and '
        '[www.example.com/docs](https://example.com/b) and '
        '[https://example.com](https://www.example.com).',
      );

      expect(find.textContaining('(', findRichText: true), findsNothing);
    });

    testWidgets('mail shows its address unless the words are it', (
      tester,
    ) async {
      await show(
        tester,
        '[write to Ana](mailto:ana@example.com) and '
        '[ana@example.com](mailto:ana@example.com).',
      );

      expect(
        find.textContaining(
          'write to Ana (ana@example.com)',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('ana@example.com (', findRichText: true),
        findsNothing,
      );
    });

    testWidgets('words that only look like another host are not trusted', (
      tester,
    ) async {
      await show(tester, '[good.com@evil.example](https://evil.example).');

      expect(
        find.textContaining(
          'good.com@evil.example (evil.example)',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'a lookalike host shows in Punycode, and its words do not pass',
      (tester) async {
        await show(
          tester,
          '[example.com](https://ex\u0430mple.com/login) and '
          '[ex\u0430mple.com](https://ex\u0430mple.com) and '
          '[b\u00fccher.example](https://xn--bcher-kva.example).',
        );

        expect(
          find.textContaining(
            'example.com (xn--exmple-4nf.com)',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'ex\u0430mple.com (xn--exmple-4nf.com)',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('bücher.example (', findRichText: true),
          findsNothing,
        );
      },
    );

    test('destination compares the Punycode forms', () {
      Uri uri(String url) => KapyAiMarkdown.safeLink(url)!;
      expect(
        KapyAiMarkdown.destination(
          uri('https://ex\u0430mple.com'),
          'example.com',
        ),
        'xn--exmple-4nf.com',
      );
      expect(
        KapyAiMarkdown.destination(
          uri('https://b\u00fccher.example/a'),
          'BÜCHER.example/x',
        ),
        'xn--bcher-kva.example',
      );
      expect(
        KapyAiMarkdown.destination(
          uri('https://xn--bcher-kva.example'),
          'bücher.example',
        ),
        isNull,
      );
      expect(
        KapyAiMarkdown.destination(uri('https://example.com'), 'exämple.com'),
        'example.com',
      );
    });

    testWidgets('a link left as plain words gets no host', (tester) async {
      await show(tester, '[this](javascript:alert(1)) now.');

      expect(find.textContaining('(', findRichText: true), findsNothing);
    });

    testWidgets('mailto opens when tapped', (tester) async {
      await show(tester, 'Write to [me](mailto:me@example.com).');

      tapLinksIn(tester, 'Write to');
      expect(launched, [Uri.parse('mailto:me@example.com')]);
    });

    for (final bad in [
      'javascript:alert(1)',
      'file:///etc/passwd',
      'kapynotes://hide-all',
      'data:text/html;base64,AAAA',
      'tel:+123',
      'https:///nohost',
      '//example.com',
      'example.com',
    ]) {
      testWidgets('$bad is plain text, and nothing launches', (tester) async {
        await show(tester, 'Run [this link]($bad) now.');

        expect(
          find.textContaining('this link', findRichText: true),
          findsOneWidget,
        );
        tapLinksIn(tester, 'this link');
        expect(launched, isEmpty);
      });
    }

    testWidgets('HTML is shown as the text it is', (tester) async {
      await show(
        tester,
        '<img src="https://evil.example/pixel.png"> <script>alert(1)</script>',
      );

      expect(find.byType(Image), findsNothing);
      expect(
        find.textContaining(
          '<img src="https://evil.example/pixel.png">',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('<script>alert(1)</script>', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('a markdown image is not fetched or drawn', (tester) async {
      await show(tester, 'Look: ![tracker](https://evil.example/p.png)');

      expect(find.byType(Image), findsNothing);
      expect(launched, isEmpty);
    });

    testWidgets('headings, lists, emphasis and code render as text', (
      tester,
    ) async {
      await show(
        tester,
        '# Plan\n\n- one\n- **two**\n\n1. first\n2. second\n\nUse `calc` and *this*.\n\n```\nlet x = 1;\n```',
      );

      for (final text in [
        'Plan',
        'one',
        'two',
        'first',
        'second',
        'let x = 1;',
      ]) {
        expect(
          find.textContaining(text, findRichText: true),
          findsWidgets,
          reason: text,
        );
      }
    });
  });

  group('empty', () {
    testWidgets('offers its suggestions, and asks with the one tapped', (
      tester,
    ) async {
      String? asked;
      await tester.pumpWidget(
        _harness(
          KapyAiEmpty(
            suggestions: const ['One', 'Two'],
            onAsk: (text) => asked = text,
          ),
        ),
      );

      await tester.tap(find.text('Two'));
      expect(asked, 'Two');
      expect(
        find.text('Hidden notes are used only while unlocked'),
        findsOneWidget,
      );
      expect(find.text('Hidden notes are never used'), findsNothing);
    });

    testWidgets('where room is short, as over a keyboard, Kapy goes first, '
        'then the notice', (tester) async {
      Future<void> pumpIn(double height) => tester.pumpWidget(
        _harness(
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: height,
              child: const KapyAiEmpty(
                suggestions: [],
                onAsk: _ignore,
                line: 'What should I do with this?',
                notice: SizedBox(
                  key: ValueKey('notice'),
                  height: 100,
                  child: Text('Kapy AI Cloud is part of Pro'),
                ),
              ),
            ),
          ),
        ),
      );
      // Left out, they stay built, for their state, but take no room and
      // draw nothing.
      final kapy = find.byType(Image).hitTestable();
      final notice = find.text('Kapy AI Cloud is part of Pro').hitTestable();
      final line = find.text('What should I do with this?').hitTestable();

      await pumpIn(600);
      expect(kapy, findsOneWidget);
      expect(notice, findsOneWidget);
      expect(tester.takeException(), isNull);

      await pumpIn(230);
      expect(kapy, findsNothing);
      expect(notice, findsOneWidget);
      expect(line, findsOneWidget);
      expect(tester.takeException(), isNull);

      await pumpIn(120);
      expect(kapy, findsNothing);
      expect(notice, findsNothing);
      expect(line, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('goldens', () {
    final frame = GlobalKey();

    Future<void> shoot(
      WidgetTester tester,
      String name,
      Widget panel, {
      Brightness brightness = Brightness.dark,
      Future<void> Function()? then,
      double width = 360,
    }) async {
      tester.view.physicalSize = Size(width + 40, 760);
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
                  height: 720,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: context.palette.sidebarBackground,
                    border: Border.all(color: context.palette.separator),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: panel,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      if (then != null) await then();
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(
        find.byKey(frame),
        matchesGoldenFile('goldens/kapy_ai_$name.png'),
      );
    }

    FakeKapyAi withLatest() =>
        FakeKapyAi(
          pro: true,
          usage: CloudUsage(
            remaining: 412,
            limit: 500,
            resetsAt: DateTime(2026, 12),
          ),
        )..set(
          model: KapyModel.cloud,
          current: _chat(
            'c1',
            'Dentist',
            messages: [
              _question('What did the dentist say?'),
              _answer(
                'None of your notes this week mention the dentist. You have '
                'a few open tasks: book the Lisbon hotel and pay the '
                'electricity bill by 20 Nov.',
                model: KapyModel.cloud,
                latest: 3,
                leftOut: const [
                  'No note mentions “dentist”, so Kapy AI read your latest '
                      'notes. Type @ to pick others.',
                ],
                read: [
                  KapyNoteRef(
                    noteId: 'n1',
                    title: 'Trip budget',
                    edited: DateTime(2026, 11, 16),
                  ),
                  KapyNoteRef(
                    noteId: 'n2',
                    title: 'Lisbon flights',
                    edited: DateTime(2026, 11, 14),
                  ),
                  KapyNoteRef(
                    noteId: 'n3',
                    title: 'Packing list',
                    edited: DateTime(2026, 11, 12),
                  ),
                ],
              ),
            ],
          ),
        );

    FakeKapyAi withAnswer({bool pro = true, bool media = false}) =>
        FakeKapyAi(
            pro: pro,
            usage: CloudUsage(
              remaining: 412,
              limit: 500,
              resetsAt: DateTime(2026, 12),
            ),
          )
          ..set(
            model: KapyModel.cloud,
            current: _chat(
              'c1',
              'Trip budget',
              messages: [
                _question('How much have I set aside for flights?'),
                _answer(
                  'You have set aside **900** for flights across two notes: '
                  '600 for the outbound leg and 300 for the return. The hotel is '
                  'budgeted separately.',
                  model: KapyModel.cloud,
                  matching: 7,
                  leftOut: [
                    if (media)
                      'Left out 4 pictures. Kapy AI looks at up to 8 in one answer.',
                  ],
                  credits: media ? 2 : null,
                  read: [
                    KapyNoteRef(
                      noteId: 'n1',
                      title: 'Trip budget',
                      edited: DateTime(2026, 11, 16),
                      media: media
                          ? const KapyMediaRead(pictures: 2, files: ['abc'])
                          : null,
                    ),
                    KapyNoteRef(
                      noteId: 'n2',
                      title: 'Lisbon flights',
                      edited: DateTime(2026, 11, 3),
                    ),
                    KapyNoteRef(
                      noteId: 'n3',
                      title: 'Packing list',
                      edited: DateTime(2026, 10, 21),
                    ),
                  ],
                ),
              ],
            ),
          )
          ..media.addAll({if (media) 'n1': '2 pictures · budget.pdf'});

    Widget panelFor(FakeKapyAi ai, {String? noteId, VoidCallback? onUpgrade}) {
      final controller = KapyAiPanelController()..open(noteId: noteId);
      addTearDown(controller.dispose);
      return _panel(
        ai,
        controller,
        onUpgrade: onUpgrade,
        titles: const {
          'n1': 'Trip budget',
          'n2': 'Lisbon flights',
          'n3': 'Packing list',
        },
      );
    }

    for (final brightness in Brightness.values) {
      final suffix = brightness.name;

      testWidgets('the panel with an answer, $suffix', (tester) async {
        await shoot(
          tester,
          'panel_answer_$suffix',
          panelFor(withAnswer(), noteId: 'n1'),
          brightness: brightness,
        );
      });

      testWidgets('an answer from the latest notes, when no note matched, '
          '$suffix', (tester) async {
        await shoot(
          tester,
          'panel_latest_$suffix',
          panelFor(withLatest()),
          brightness: brightness,
        );
      });

      testWidgets('an answer that looked at pictures and a file, $suffix', (
        tester,
      ) async {
        await shoot(
          tester,
          'panel_media_$suffix',
          panelFor(withAnswer(media: true), noteId: 'n1'),
          brightness: brightness,
        );
      });

      testWidgets('a question that came with files, and more waiting to '
          'go, $suffix', (tester) async {
        const receipt = KapyAttachment(
          kind: KapyAttachmentKind.picture,
          hash:
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          name: 'IMG_2041.jpg',
          mime: 'image/jpeg',
          bytes: 210000,
        );
        const lease = KapyAttachment(
          kind: KapyAttachmentKind.file,
          hash:
              'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          name: 'Lease agreement, flat 4B.pdf',
          mime: 'application/pdf',
          bytes: 820000,
        );
        const call = KapyAttachment(
          kind: KapyAttachmentKind.audio,
          hash:
              'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
          name: 'Call with Rahul.m4a',
          mime: 'audio/mp4',
          bytes: 1200000,
        );
        const site = KapyAttachment(
          kind: KapyAttachmentKind.video,
          hash:
              'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd',
          name: 'Site visit.mov',
          mime: 'video/quicktime',
          bytes: 9000000,
        );
        final ai =
            FakeKapyAi(
              pro: true,
              usage: CloudUsage(
                remaining: 412,
                limit: 500,
                resetsAt: DateTime(2026, 12),
              ),
            )..set(
              model: KapyModel.cloud,
              current: _chat(
                'c1',
                'Rent and the pharmacy',
                messages: [
                  KapyMessage(
                    id: 'q',
                    role: KapyRole.user,
                    text:
                        'How much is the deposit, and what did the '
                        'pharmacy cost?',
                    at: _now,
                    attached: const [lease, receipt],
                  ),
                  _answer(
                    'The deposit is **₹64,000**, refundable within 30 days '
                    'of moving out. The pharmacy came to **₹287**.',
                    model: KapyModel.cloud,
                  ),
                ],
              ),
            );
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        controller.attachments.restore(ai, const [call, site]);
        await shoot(
          tester,
          'panel_attached_$suffix',
          _panel(ai, controller),
          brightness: brightness,
        );
      });

      testWidgets('the composer\'s cost on a phone-wide panel, $suffix', (
        tester,
      ) async {
        await shoot(
          tester,
          'composer_cloud_narrow_$suffix',
          panelFor(
            FakeKapyAi(
              pro: true,
              usage: CloudUsage(
                remaining: 1412,
                limit: 2000,
                resetsAt: DateTime(2026, 12),
              ),
            )..set(model: KapyModel.cloud),
            noteId: 'n1',
          ),
          brightness: brightness,
          width: 320,
        );
      });

      testWidgets('the empty panel, $suffix', (tester) async {
        await shoot(
          tester,
          'empty_$suffix',
          panelFor(FakeKapyAi(pro: true), noteId: 'n1'),
          brightness: brightness,
        );
      });

      testWidgets('a new chat Kapy AI Cloud cannot answer yet, $suffix', (
        tester,
      ) async {
        final controller = KapyAiPanelController()..open(noteId: 'n1');
        addTearDown(controller.dispose);
        await shoot(
          tester,
          'locked_up_front_$suffix',
          _panel(
            _LockedUpFront(
              const KapyCloudLocked(
                signIn: true,
                upgrade: true,
                fallbacks: [FakeKapyAi.appleIntelligence],
              ),
            )..set(model: KapyModel.cloud),
            controller,
            titles: const {'n1': 'Trip budget'},
            onManage: () {},
            onSignIn: () {},
            onUpgrade: () {},
          ),
          brightness: brightness,
        );
      });

      testWidgets('the chats, $suffix', (tester) async {
        final ai = FakeKapyAi(
          chatList: [
            _chat('today', 'Trip budget', at: _now),
            _chat('today2', 'What did I plan for Friday?', at: _now),
            _chat('yesterday', 'Lisbon ideas', at: DateTime(2026, 11, 16, 9)),
            _chat('week', 'Weekly plan', at: DateTime(2026, 11, 12)),
            _chat('october', 'Boiler quote', at: DateTime(2026, 10, 3)),
          ],
        )..set(current: _chat('today', 'Trip budget'));
        await shoot(
          tester,
          'chats_$suffix',
          KapyAiChats(kapyAi: ai, now: _now, onOpened: () {}),
          brightness: brightness,
        );
      });
    }

    Future<void> picker(
      WidgetTester tester,
      String name,
      FakeKapyAi ai, {
      Brightness brightness = Brightness.dark,
    }) => shoot(
      tester,
      name,
      // Where Pro can be bought, as in the app, its row can be chosen.
      panelFor(ai, noteId: 'n1', onUpgrade: () {}),
      brightness: brightness,
      then: () async {
        await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
        await tester.pump();
      },
    );

    final pro = FakeKapyAi(
      pro: true,
      usage: CloudUsage(
        remaining: 412,
        limit: 500,
        resetsAt: DateTime(2026, 12),
      ),
      accountList: const [_codexConnected, _claudeConnected, _routerConnected],
    )..set(model: KapyModel.cloud);

    testWidgets('the picker on Pro with accounts, dark', (tester) async {
      await picker(tester, 'picker_pro_dark', pro);
    });

    testWidgets('the picker on Pro with accounts, light', (tester) async {
      await picker(
        tester,
        'picker_pro_light',
        pro,
        brightness: Brightness.light,
      );
    });

    testWidgets('the picker on Free with no account', (tester) async {
      await picker(
        tester,
        'picker_free_dark',
        FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.ready,
            model: FakeKapyAi.gemma,
            totalBytes: 2600000000,
            receivedBytes: 2600000000,
          ),
          accountList: const [
            KapyAccountState(
              kind: KapyAccountKind.codex,
              status: KapyAccountStatus.notConnected,
            ),
            KapyAccountState(
              kind: KapyAccountKind.claudeCode,
              status: KapyAccountStatus.notConnected,
            ),
            KapyAccountState(
              kind: KapyAccountKind.openRouter,
              status: KapyAccountStatus.notConnected,
            ),
          ],
        ),
      );
    });

    testWidgets('the picker on a phone with no on-device model', (
      tester,
    ) async {
      await picker(
        tester,
        'picker_phone_dark',
        FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.unavailable,
          ),
          accountList: const [
            KapyAccountState(
              kind: KapyAccountKind.openRouter,
              status: KapyAccountStatus.connected,
              models: [FakeKapyAi.gemini],
              detail: '4f2a',
            ),
          ],
        )..set(model: FakeKapyAi.gemini),
      );
    });

    Future<void> held(
      WidgetTester tester,
      String name,
      KapyPending pending, {
      FakeKapyAi? ai,
      Brightness brightness = Brightness.dark,
    }) {
      final fake = ai ?? FakeKapyAi(pro: true);
      fake.set(
        current: _chat(
          'c1',
          'Trip',
          messages: [_question('What did I budget?')],
        ),
        pending: pending,
      );
      return shoot(
        tester,
        name,
        panelFor(fake, noteId: 'n1'),
        brightness: brightness,
      );
    }

    testWidgets('Cloud’s first-use notice', (tester) async {
      await held(tester, 'state_cloud_consent_dark', const KapyCloudConsent());
    });

    testWidgets('a signed-out Codex', (tester) async {
      await held(
        tester,
        'state_codex_signed_out_dark',
        const KapyAccountError(
          account: KapyAccountKind.codex,
          model: FakeKapyAi.gpt,
        ),
      );
    });

    testWidgets('the limit reached', (tester) async {
      await held(
        tester,
        'state_limit_dark',
        KapyLimitReached(
          resetsAt: DateTime(2026, 12),
          fallback: FakeKapyAi.appleIntelligence,
        ),
        ai: FakeKapyAi(
          pro: true,
          usage: CloudUsage(
            remaining: 0,
            limit: 500,
            resetsAt: DateTime(2026, 12),
          ),
        ),
      );
    });

    testWidgets('Codex’s first use, light', (tester) async {
      await held(
        tester,
        'state_codex_consent_light',
        const KapyAccountConsent(KapyAccountKind.codex),
        ai: FakeKapyAi(accountList: const [_codexConnected])
          ..set(model: FakeKapyAi.gpt),
        brightness: Brightness.light,
      );
    });

    testWidgets('the download in progress, light', (tester) async {
      await held(
        tester,
        'state_downloading_light',
        const KapyDownloading(received: 1100000000, total: 2600000000),
        ai: FakeKapyAi(
          deviceState: const DeviceModelState(
            status: DeviceModelStatus.downloading,
            model: FakeKapyAi.gemma,
            totalBytes: 2600000000,
            receivedBytes: 1100000000,
          ),
        ),
        brightness: Brightness.light,
      );
    });

    group('a change', () {
      const kyoto = {
        'n1': 'Kyoto in April',
        'n4': 'Kyoto packing',
        'n5': 'Rahul Sharma, Acme Corp',
      };
      const tasks = KapyAct(
        status: KapyActStatus.applied,
        changed: 2,
        tasks: 2,
        noteId: 'n1',
        lines: [
          (added: false, text: 'Suica card'),
          (added: false, text: 'rain jacket'),
          (added: true, text: 'Buy a Suica card'),
          (added: true, text: 'Pack the rain jacket'),
        ],
      );

      KapyMessage answer(
        String text, {
        KapyAct? act,
        KapyModel model = KapyModel.cloud,
        List<String> leftOut = const [],
        int? credits,
        KapyWeb? web,
      }) => KapyMessage(
        id: 'a',
        role: KapyRole.assistant,
        text: text,
        at: _now,
        model: model,
        leftOut: leftOut,
        credits: credits,
        act: act,
        web: web,
      );

      Future<void> change(
        WidgetTester tester,
        String name,
        String question,
        KapyMessage? reply, {
        required Brightness brightness,
        required bool phone,
        bool undoable = false,
        bool applicable = false,
        KapyPending? pending,
        Future<void> Function()? then,
        bool attached = true,
        List<KapySearchLine> searching = const [],
        bool webSearch = true,
      }) {
        final ai =
            FakeKapyAi(
                pro: true,
                usage: CloudUsage(
                  remaining: 494,
                  limit: 500,
                  resetsAt: DateTime(2026, 12),
                ),
              )
              ..set(
                model: KapyModel.cloud,
                current: _chat(
                  'c1',
                  'Kyoto in April',
                  messages: [_question(question), ?reply],
                ),
                pending: pending,
                answering: searching.isNotEmpty,
              )
              ..searchLines = searching;
        if (!webSearch) ai.webSearch = false;
        if (undoable) ai.undoable.add('a');
        if (applicable) ai.applicable.add('a');
        final controller = KapyAiPanelController()
          ..open(noteId: attached ? 'n1' : null);
        addTearDown(controller.dispose);
        return shoot(
          tester,
          name,
          _panel(ai, controller, titles: kyoto, inSheet: phone),
          brightness: brightness,
          width: phone ? 390 : 360,
          then: then,
        );
      }

      // KAP-1050.
      for (final (phone, brightness) in [
        (false, Brightness.light),
        (true, Brightness.dark),
      ]) {
        final where = '${phone ? 'phone' : 'desktop'}_${brightness.name}';
        testWidgets('looking something up on the device, $where', (
          tester,
        ) async {
          final ai = FakeKapyAi(pro: true)
            ..set(
              model: KapyModel.cloud,
              current: _chat(
                'c1',
                'Rent agreement',
                model: KapyModel.cloud,
                messages: [_question('When does my lease end?')],
              ),
              answering: true,
            )
            ..lookingLine = 'Looking for “rent agreement”';
          final controller = KapyAiPanelController()..open();
          addTearDown(controller.dispose);
          await shoot(
            tester,
            'looking_up_$where',
            _panel(ai, controller, inSheet: phone),
            brightness: brightness,
            width: phone ? 390 : 360,
          );
        });

        testWidgets('kept without "remember", the first time, $where', (
          tester,
        ) async {
          final ai = FakeKapyAi(pro: true)
            ..set(
              model: KapyModel.cloud,
              current: _chat(
                'c1',
                'Recipes',
                model: KapyModel.cloud,
                messages: [
                  _question("I'm vegetarian. Which recipes can I make?"),
                  _answer(
                    'Rajma chawal and the banana bread, from your Recipes '
                    'notebook.',
                    model: KapyModel.cloud,
                    looked: true,
                    read: [
                      KapyNoteRef(
                        noteId: 'n1',
                        title: 'Rajma chawal',
                        edited: DateTime(2026, 11, 16),
                      ),
                      KapyNoteRef(
                        noteId: 'n2',
                        title: 'Banana bread',
                        edited: DateTime(2026, 11, 14),
                      ),
                    ],
                  ),
                ],
              ),
            )
            ..memoryNotes['q'] = const KapyMemoryNote(
              remembered: ["You're vegetarian"],
              firstNoticed: true,
            );
          final controller = KapyAiPanelController()..open();
          addTearDown(controller.dispose);
          await shoot(
            tester,
            'remembered_first_$where',
            _panel(
              ai,
              controller,
              titles: const {'n1': 'Rajma chawal', 'n2': 'Banana bread'},
              inSheet: phone,
            ),
            brightness: brightness,
            width: phone ? 390 : 360,
          );
        });
      }

      for (final phone in [false, true]) {
        final where = '${phone ? 'phone' : 'desktop'}_light';
        // KAP-988.
        testWidgets('a question held for somebody signed out, with a new '
            'account\'s days of Pro, $where', (tester) async {
          final ai = FakeKapyAi()
            ..trialOffer = 14
            ..set(
              model: KapyModel.cloud,
              current: _chat(
                'c1',
                'Kyoto in April',
                model: KapyModel.cloud,
                messages: [_question('What did I plan for Kyoto?')],
              ),
              pending: const KapyCloudLocked(
                signIn: true,
                upgrade: true,
                fallbacks: [FakeKapyAi.appleIntelligence],
              ),
            );
          final controller = KapyAiPanelController()..open(noteId: 'n1');
          addTearDown(controller.dispose);
          await shoot(
            tester,
            'locked_trial_offer_$where',
            _panel(
              ai,
              controller,
              titles: kyoto,
              inSheet: phone,
              onManage: () {},
              onSignIn: () {},
              onUpgrade: () {},
            ),
            brightness: Brightness.light,
            width: phone ? 390 : 360,
          );
        });
      }

      for (final brightness in Brightness.values) {
        for (final phone in [false, true]) {
          final where = '${phone ? 'phone' : 'desktop'}_${brightness.name}';

          testWidgets('the card after a change, $where', (tester) async {
            await change(
              tester,
              'change_made_$where',
              'Turn these into tasks',
              answer(
                'The two lines under Before we go are tasks now.',
                act: tasks,
              ),
              brightness: brightness,
              phone: phone,
              undoable: true,
            );
          });

          testWidgets('Show changes open, $where', (tester) async {
            await change(
              tester,
              'change_shown_$where',
              'Turn these into tasks',
              answer(
                'The two lines under Before we go are tasks now.',
                act: tasks,
              ),
              brightness: brightness,
              phone: phone,
              undoable: true,
              then: () => tester.tap(find.text('Show changes')),
            );
          });

          testWidgets('a change undone, $where', (tester) async {
            await change(
              tester,
              'change_undone_$where',
              'Turn these into tasks',
              answer(
                'The two lines under Before we go are tasks now.',
                act: const KapyAct(
                  status: KapyActStatus.undone,
                  changed: 2,
                  tasks: 2,
                  noteId: 'n1',
                ),
              ),
              brightness: brightness,
              phone: phone,
            );
          });

          testWidgets('a suggestion, $where', (tester) async {
            await change(
              tester,
              'change_suggested_$where',
              'Add a packing list',
              answer(
                'Here is a packing list for the trip, as a new note.',
                act: const KapyAct(
                  status: KapyActStatus.suggested,
                  added: 4,
                  lines: [
                    (added: true, text: 'Kyoto packing'),
                    (added: true, text: 'Passport'),
                    (added: true, text: 'Plug adapter'),
                    (added: true, text: 'Walking shoes'),
                  ],
                ),
              ),
              brightness: brightness,
              phone: phone,
              applicable: true,
            );
          });

          testWidgets('a change the model here can’t make, $where', (
            tester,
          ) async {
            await change(
              tester,
              'change_cant_$where',
              'Turn these into tasks',
              answer(
                'With the model on this device, Kapy AI can only add to '
                'notes. Pick Kapy AI Cloud to change what’s there.',
                model: FakeKapyAi.appleIntelligence,
              ),
              brightness: brightness,
              phone: phone,
            );
          });

          testWidgets('a change asked to look something up, made from what '
              'the model knows, $where', (tester) async {
            await change(
              tester,
              'change_known_$where',
              'Research when the cherry blossoms peak and add a section',
              answer(
                'Added a Cherry blossoms section after Day 1.',
                leftOut: const [
                  'Nothing was looked up online. This comes from what Kapy AI '
                      'already knows.',
                ],
                act: const KapyAct(
                  status: KapyActStatus.applied,
                  added: 3,
                  noteId: 'n1',
                  lines: [
                    (added: true, text: 'Cherry blossoms'),
                    (added: true, text: 'Usually late March to early April.'),
                    (added: true, text: 'Philosopher’s Path early in the day.'),
                  ],
                ),
              ),
              brightness: brightness,
              phone: phone,
              undoable: true,
            );
          });

          testWidgets('a change that searched the web, with its words and '
              'sites, $where', (tester) async {
            await change(
              tester,
              'change_searched_$where',
              'Look up the visa rules and add them to this note',
              answer(
                'Added the visa rules to this note, from 3 sites.',
                credits: 3,
                web: const KapyWeb(
                  status: KapyWebStatus.searched,
                  words: [
                    'Portugal Schengen visa Indian citizens',
                    'Schengen visa documents VFS India',
                  ],
                  sources: [
                    (url: 'https://www.vfsglobal.com/', title: 'VFS Global'),
                    (url: 'https://vistos.mne.gov.pt/', title: 'Vistos'),
                    (
                      url: 'https://www.schengenvisainfo.com/',
                      title: 'Schengen Visa Info',
                    ),
                  ],
                ),
                act: const KapyAct(
                  status: KapyActStatus.applied,
                  added: 6,
                  noteId: 'n1',
                  sources: [
                    'https://www.vfsglobal.com/',
                    'https://vistos.mne.gov.pt/',
                    'https://www.schengenvisainfo.com/',
                  ],
                ),
              ),
              brightness: brightness,
              phone: phone,
              undoable: true,
            );
          });

          testWidgets('before the first search, $where', (tester) async {
            await change(
              tester,
              'web_notice_$where',
              'Is Pena Palace open on Mondays?',
              null,
              brightness: brightness,
              phone: phone,
              pending: const KapyWebSearchAsk([
                'Pena Palace opening hours Monday',
              ]),
            );
          });

          testWidgets('before a search on words from the notes, $where', (
            tester,
          ) async {
            await change(
              tester,
              'web_notice_note_words_$where',
              'Is it open late on Fridays?',
              null,
              brightness: brightness,
              phone: phone,
              pending: const KapyWebSearchAsk(
                ['Bombay Canteen opening hours Friday'],
                fromNotes: ['Bombay Canteen'],
                first: false,
              ),
            );
          });

          testWidgets('searching, $where', (tester) async {
            await change(
              tester,
              'web_searching_$where',
              'Look up the visa rules and add them to this note',
              null,
              brightness: brightness,
              phone: phone,
              searching: const [
                (words: 'Portugal Schengen visa Indian citizens', done: true),
                (words: 'Schengen visa documents VFS India', done: false),
              ],
            );
          });

          testWidgets('an answer with its sources, $where', (tester) async {
            await change(
              tester,
              'web_sources_$where',
              'Is Pena Palace open on Mondays?',
              answer(
                'Yes. Pena Palace is open every day, Mondays included, from '
                '9:30 to 18:30, with the last entry at 17:45.',
                credits: 3,
                web: const KapyWeb(
                  status: KapyWebStatus.searched,
                  words: ['Pena Palace opening hours Monday'],
                  sources: [
                    (url: 'https://www.parquesdesintra.pt/en/', title: 'P'),
                    (url: 'https://www.visitportugal.com/', title: 'V'),
                    (url: 'https://www.timeout.com/lisbon', title: 'T'),
                  ],
                ),
              ),
              brightness: brightness,
              phone: phone,
            );
          });

          testWidgets('searching switched off, $where', (tester) async {
            await change(
              tester,
              'web_off_$where',
              'Is Pena Palace open on Mondays?',
              answer(
                'I can’t check this live. As far as I know, Pena Palace opens '
                'every day, Mondays included, but its hours change with the '
                'seasons, so check before you go.',
                web: const KapyWeb(
                  status: KapyWebStatus.off,
                  words: ['Pena Palace opening hours Monday'],
                ),
              ),
              brightness: brightness,
              phone: phone,
              webSearch: false,
            );
          });

          testWidgets('a note made from what was sent, with its task and '
              'a date that has passed this year, $where', (tester) async {
            await change(
              tester,
              'change_task_note_$where',
              'Remind me to call this client on 7th Dec',
              answer(
                'Made a note for Rahul Sharma with a task to call him.',
                act: KapyAct(
                  status: KapyActStatus.applied,
                  taskNoteId: 'n5',
                  task: KapyTaskMade(
                    text: 'Call Rahul Sharma',
                    when: AskWhen(
                      DateTime(2027, 12, 7),
                      minute: 540,
                      nextYear: true,
                    ),
                    reminds: true,
                  ),
                ),
              ),
              brightness: brightness,
              phone: phone,
              undoable: true,
              attached: false,
            );
          });

          testWidgets('what Kapy AI did in the app, with steps that wait for '
              'a tap and what it couldn’t do, $where', (tester) async {
            await change(
              tester,
              'change_actions_$where',
              'Pin Pricing, turn on dark mode, delete Old list and sign me out',
              answer(
                'Pinned Pricing and turned on dark mode. Deleting Old list and '
                'signing out are ready for you to confirm.',
                act: const KapyAct(
                  status: KapyActStatus.applied,
                  done: ['Pinned “Pricing”', 'Set “Light or dark” to Dark'],
                  steps: [
                    KapyStep(
                      KapyStepKind.deleteNote,
                      'Delete “Old list”',
                      id: 'old',
                    ),
                    KapyStep(KapyStepKind.signOut, 'Sign out of this device'),
                  ],
                  refused: ['There’s no note called “Taxes”.'],
                ),
              ),
              brightness: brightness,
              phone: phone,
              undoable: true,
              attached: false,
            );
          });
        }
      }
    });
  });
}

/// A Kapy AI whose chosen way can't answer, said before anything is asked.
class _LockedUpFront extends FakeKapyAi {
  _LockedUpFront(this.locked);

  final KapyCloudLocked? locked;

  @override
  KapyCloudLocked? get lockedUpFront => locked;
}
