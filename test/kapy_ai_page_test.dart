import 'dart:async';

import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_attach.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_page.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// The phone's Kapy AI page (M04) on its own, the way the bar mounts it.

final _now = DateTime(2026, 11, 19, 9);

KapyChat _chat(
  String id,
  String title,
  DateTime at, {
  List<KapyMessage> messages = const [],
}) => KapyChat(
  id: id,
  title: title,
  createdAt: at,
  updatedAt: at,
  model: KapyModel.cloud,
  messages: messages,
);

KapyMessage _said(KapyRole role, String text) =>
    KapyMessage(id: '$role-$text', role: role, text: text, at: _now);

List<KapyChat> get _chats => [
  _chat(
    'a',
    'What is left on Call with Arjun',
    DateTime(2026, 11, 19, 8, 58),
    messages: [
      _said(KapyRole.user, 'What is left on Call with Arjun?'),
      _said(KapyRole.assistant, 'Send the deck and book the room.'),
    ],
  ),
  _chat('b', 'What did I plan for this week?', DateTime(2026, 11, 19, 7, 40)),
  _chat(
    'c',
    'Find my notes about Lisbon',
    DateTime(2026, 11, 18, 18, 20),
    messages: [
      _said(KapyRole.user, 'Find my notes about Lisbon'),
      _said(
        KapyRole.assistant,
        '\n\n- **Four days** in [May](kapy://note/9), from the _Lisbon trip_ note',
      ),
    ],
  ),
  _chat('d', 'Price of 40 seats a month', DateTime(2026, 11, 17, 10)),
  _chat('e', 'Summarise the offsite notes', DateTime(2026, 11, 14, 16)),
  _chat('f', 'Budget for the October trip', DateTime(2026, 10, 9, 12)),
];

FakeKapyAi _ai({bool pro = true, List<KapyChat>? chats}) =>
    FakeKapyAi(pro: pro, chatList: chats ?? _chats)
      ..set(model: KapyModel.cloud);

final _account = SizedBox.square(
  key: ValueKey('account'),
  dimension: 32,
  child: DecoratedBox(
    decoration: BoxDecoration(color: Color(0xFF2A2824), shape: BoxShape.circle),
    child: Center(
      child: Text(
        'S',
        style: TextStyle(
          fontFamily: AppFonts.ui,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Color(0xFFE2DCCF),
        ),
      ),
    ),
  ),
);

Future<void> _pump(
  WidgetTester tester,
  FakeKapyAi ai, {
  Key? key,
  VoidCallback? onOpenChat,
  Future<void> Function()? onUpgrade,
  double textScale = 1,
  Size size = const Size(393, 852),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      debugShowCheckedModeBanner: false,
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: const EdgeInsets.only(top: 62, bottom: 34),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          extendBody: true,
          body: KapyAiPage(
            key: key,
            kapyAi: ai,
            onOpenChat: onOpenChat ?? () {},
            onManageAccounts: () {},
            onUpgrade: onUpgrade,
            account: _account,
            now: () => _now,
          ),
          bottomNavigationBar: const SizedBox(height: 86),
        ),
      ),
    ),
  );
  await tester.pump();
}

List<String> _shown(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(find.byType(Text)))
    if (text.data != null) text.data!,
];

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
  });
  tearDown(() => kapyAiAvailable = wasAvailable);

  testWidgets("the page's name is handwritten, Shantell 30/36 at 500", (
    tester,
  ) async {
    await _pump(tester, _ai());
    final title = tester
        .widget<Text>(find.byKey(const ValueKey('phone-list-title')))
        .style!;
    expect(title.fontFamily, AppFonts.hand);
    expect(title.fontSize, 30);
    expect(title.height, 36 / 30);
    expect(
      title.fontVariations,
      contains(FontVariation('wght', AppWeight.drawn(500))),
    );
  });

  testWidgets('heads it as 2MVR-0 does: the sparkle and its name, New chat '
      'and the account, then search', (tester) async {
    await _pump(tester, _ai());

    final title = find.byKey(const ValueKey('phone-list-title'));
    expect(tester.widget<Text>(title).data, 'Kapy AI');
    final sparkle = find.byWidgetPredicate(
      (widget) =>
          widget is KapyIcon && widget.icon == KapyIcons.sparklesOutlined,
    );
    expect(sparkle, findsOneWidget);
    expect(tester.getCenter(sparkle).dx, lessThan(tester.getTopLeft(title).dx));
    final newChat = find.byKey(const ValueKey('kapy-ai-page-new-chat'));
    expect(tester.getSize(newChat).height, 36);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('kapy-ai-page-new-chat-target')))
          .height,
      44,
      reason: 'a 44 target to a finger',
    );
    expect(
      tester.getTopRight(newChat).dx,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey('account'))).dx),
    );
    expect(find.byKey(const ValueKey('sidebar-search-box')), findsOneWidget);
    expect(find.text('Search chats'), findsOneWidget);
    expect(find.text('Ask Kapy AI'), findsOneWidget);
  });

  testWidgets('groups past chats in a card each, newest first, one line a '
      'chat with its time, or its day before yesterday', (tester) async {
    await _pump(tester, _ai());

    expect(
      _shown(tester),
      containsAllInOrder([
        'Today',
        'What is left on Call with Arjun',
        '8:58',
        'What did I plan for this week?',
        '7:40',
        'Yesterday',
        'Find my notes about Lisbon',
        '18:20',
        'Previous 7 days',
        'Price of 40 seats a month',
        'Tue 17',
        'Summarise the offsite notes',
        'Sat 14',
        'October',
        'Budget for the October trip',
        '9 Oct',
      ]),
    );
    expect(find.text('Send the deck and book the room.'), findsNothing);
    final cards = find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).borderRadius ==
              BorderRadius.circular(AppRadii.card),
    );
    expect(
      find.ancestor(of: find.text('7:40'), matching: cards),
      findsOneWidget,
    );
    final row = find.byKey(const ValueKey('kapy-ai-page-chat-a'));
    expect(tester.getSize(row).height, 44);
    expect(
      tester.getTopLeft(find.text('Today')).dx,
      tester.getTopLeft(find.ancestor(of: row, matching: cards)).dx,
      reason: 'a heading starts where its card does',
    );
    expect(find.text('Chats sync across your devices'), findsOneWidget);
  });

  testWidgets('it says the chats sync only where they do', (tester) async {
    await _pump(tester, _ai()..syncing = false);
    expect(find.textContaining('sync'), findsNothing);
  });

  testWidgets('a chat opens through Kapy AI, then the conversation shows', (
    tester,
  ) async {
    final ai = _ai();
    var opened = 0;
    await _pump(tester, ai, onOpenChat: () => opened++);

    await tester.tap(find.text('Find my notes about Lisbon'));
    expect(ai.calls, ['openChat:c']);
    expect(ai.current?.id, 'c');
    expect(opened, 1);
  });

  testWidgets('Search finds an old chat, and says when none match', (
    tester,
  ) async {
    await _pump(tester, _ai());

    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-page-search')),
      'lisbon',
    );
    await tester.pump();
    expect(find.text('Find my notes about Lisbon'), findsOneWidget);
    expect(find.text('What did I plan for this week?'), findsNothing);
    expect(find.text('Today'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-page-search')),
      'zanzibar',
    );
    await tester.pump();
    expect(find.text('No chats match'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('Price of 40 seats a month'), findsOneWidget);
  });

  testWidgets('Search reads what was said, and shows where under the title', (
    tester,
  ) async {
    await _pump(tester, _ai());

    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-page-search')),
      'deck',
    );
    await tester.pump();
    expect(find.text('What is left on Call with Arjun'), findsOneWidget);
    expect(find.text('Find my notes about Lisbon'), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('kapy-ai-page-chat-match-a')))
          .data,
      'Send the deck and book the room.',
    );

    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-page-search')),
      'lisbon',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('kapy-ai-page-chat-match-c')),
      findsNothing,
    );
  });

  test('a search needs every word somewhere in the chat', () {
    final chats = _chats;
    List<String> ids(String query) => [
      for (final chat in kapyChatsMatching(chats, query)) chat.id,
    ];
    expect(ids(''), ['a', 'b', 'c', 'd', 'e', 'f']);
    expect(ids('arjun room'), ['a']);
    expect(ids('four days lisbon'), ['c']);
    expect(ids('arjun lisbon'), isEmpty);

    final lisbon = chats[2];
    expect(
      kapyChatMatchLine(lisbon, 'four days'),
      'Four days in May, from the Lisbon trip note',
    );
    expect(kapyChatMatchLine(lisbon, 'lisbon'), isNull);
    expect(kapyChatMatchLine(lisbon, ''), isNull);

    final long = _chat(
      'g',
      'Packing',
      _now,
      messages: [
        _said(
          KapyRole.assistant,
          'Bring a light rain jacket for the evenings, then the travel adapter.',
        ),
      ],
    );
    expect(kapyChatMatchLine(long, 'adapter'), '…then the travel adapter.');
  });

  group('a new chat is the page itself (29QX-0)', () {
    void expectNewChat(WidgetTester tester) {
      expect(find.byKey(const ValueKey('kapy-ai-page-new')), findsOneWidget);
      expect(find.text('Ask about anything in your notes'), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar-search-box')), findsNothing);
      expect(find.byKey(const ValueKey('kapy-ai-page-chats')), findsNothing);
      expect(find.byType(Image), findsNothing, reason: 'no Kapy, no sheet');
      expect(find.text('Summarise what I wrote yesterday'), findsNothing);
    }

    testWidgets('New chat clears the page to its line, and the field takes '
        'the keyboard', (tester) async {
      final ai = _ai();
      await _pump(tester, ai);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-page-new-chat')));
      await tester.pump();

      expectNewChat(tester);
      final field = find.byKey(const ValueKey('kapy-ai-page-field'));
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(ai.calls, isEmpty, reason: 'nothing is made until it is asked');
    });

    testWidgets("the bar's + does the same through the page's state", (
      tester,
    ) async {
      final page = GlobalKey<KapyAiPageState>();
      await _pump(tester, _ai(), key: page);
      page.currentState!.newChat();
      await tester.pump();
      expectNewChat(tester);
    });

    testWidgets('the open tab tapped again goes back to the chats from an '
        'empty new chat, but never loses words in the field', (tester) async {
      final page = GlobalKey<KapyAiPageState>();
      await _pump(tester, _ai(), key: page);
      final chats = find.byKey(const ValueKey('kapy-ai-page-chats'));
      final field = find.byKey(const ValueKey('kapy-ai-page-field'));

      page.currentState!.newChat();
      await tester.pump();
      await tester.tap(find.byType(KapyAiModelButton));
      await tester.pump();
      expect(find.byType(KapyAiPicker), findsOneWidget);
      page.currentState!.showChats();
      await tester.pump();
      expect(chats, findsOneWidget);
      expect(find.byType(KapyAiPicker), findsNothing);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);

      page.currentState!.newChat();
      await tester.pump();
      await tester.enterText(field, 'Lisbon');
      page.currentState!.showChats();
      await tester.pump();
      expectNewChat(tester);
      expect(tester.widget<TextField>(field).controller!.text, 'Lisbon');
    });

    testWidgets('with no chats yet the page is a new chat', (tester) async {
      await _pump(tester, _ai(chats: const []));
      expectNewChat(tester);
    });
  });

  group('the field above the bar', () {
    Finder field() => find.byKey(const ValueKey('kapy-ai-page-field'));

    testWidgets('asks in a new chat, never the last one, and shows it', (
      tester,
    ) async {
      final ai = _ai();
      var opened = 0;
      await _pump(tester, ai, onOpenChat: () => opened++);

      await tester.enterText(field(), '  What is due Friday?  ');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-page-send')));
      await tester.pump();
      expect(ai.calls, ['newChat', 'ask:What is due Friday?:']);
      expect(opened, 1);
      expect(tester.widget<TextField>(field()).controller!.text, isEmpty);
    });

    testWidgets('files attached with the paperclip go with the question, '
        'with or without words', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        AppPlatform.debugTargetPlatformOverride = null;
        debugKapyAttachPicker = null;
      });
      final ai = _ai();
      await _pump(tester, ai);
      const card = KapyAttachment(
        kind: KapyAttachmentKind.picture,
        hash:
            'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
        name: 'Card.jpg',
        mime: 'image/jpeg',
        bytes: 10,
      );
      debugKapyAttachPicker = (context, source) async => [XFile('/tmp/a')];
      ai.attachBatches.add(const KapyAttachBatch(attached: [card]));
      await tester.tap(find.byKey(const ValueKey('kapy-ai-attach')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(find.text('Card.jpg'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-page-send')));
      await tester.pump();
      expect(ai.calls.last, 'ask::');
      expect(ai.askedAttached.single, [card]);
      expect(find.text('Card.jpg'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('sends nothing blank, nor while Kapy AI is still answering', (
      tester,
    ) async {
      final ai = _ai();
      var opened = 0;
      await _pump(tester, ai, onOpenChat: () => opened++);
      await tester.enterText(field(), '   ');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();

      ai.set(answering: true);
      await tester.enterText(field(), 'What is due Friday?');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(ai.calls, isEmpty);
      expect(opened, 0);
    });

    testWidgets('its model opens the picker, and a pick is the next model', (
      tester,
    ) async {
      final ai = FakeKapyAi(
        pro: true,
        chatList: _chats,
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
          receivedBytes: 2600000000,
        ),
      );
      await _pump(tester, ai);
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pumpAndSettle();
      final picker = find.byKey(const ValueKey('kapy-ai-picker'));
      expect(picker, findsOneWidget);

      await tester.tap(
        find.descendant(of: picker, matching: find.text('Kapy AI Cloud')),
      );
      await tester.pumpAndSettle();
      expect(ai.calls, ['pickModel:${KapyModel.cloud.id}']);
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsNothing);
    });

    testWidgets('on Free, Kapy AI Cloud opens the page that sells Pro, and '
        'is the next model once Pro is bought there (KAP-976)', (tester) async {
      final ai = FakeKapyAi(chatList: _chats);
      final page = Completer<void>();
      var opened = 0;
      await _pump(
        tester,
        ai,
        onUpgrade: () {
          opened++;
          return page.future;
        },
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kapy-ai-model-cloud-cloud')));
      await tester.pump();
      expect(opened, 1);
      expect(find.byKey(const ValueKey('kapy-ai-picker')), findsNothing);

      ai.pro = true;
      page.complete();
      await tester.pumpAndSettle();
      expect(ai.calls, ['pickModel:${KapyModel.cloud.id}']);
    });

    testWidgets('sits above the bar, as 2MVR-0 does', (tester) async {
      await _pump(tester, _ai());
      final box = tester.getRect(
        find.ancestor(of: field(), matching: find.byType(DecoratedBox)).first,
      );
      expect(box.left, 16);
      expect(box.right, 393 - 16);
      expect(box.bottom, 852 - 98);
    });
  });

  testWidgets('every target is at least 44 × 44 to a finger', (tester) async {
    await _pump(tester, _ai());
    final targets = [
      find.byKey(const ValueKey('sidebar-search-target')),
      find.byKey(const ValueKey('kapy-ai-page-chat-a')),
      find.byKey(const ValueKey('kapy-ai-page-chat-b')),
    ];
    for (final finder in targets) {
      final size = tester.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(44), reason: '$finder');
      expect(size.height, greaterThanOrEqualTo(44), reason: '$finder');
    }
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'on ${platform.name} a screen reader presses a chat and New chat as a '
      'tap does (KAP-365)',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final semantics = tester.ensureSemantics();
        SemanticsNode node(String key) =>
            tester.getSemantics(find.byKey(ValueKey(key)));
        Future<void> press(String key) async {
          final id = node(key).id;
          tester.semantics.tap(find.semantics.byPredicate((n) => n.id == id));
          await tester.pump();
        }

        final ai = _ai();
        var opened = 0;
        await _pump(tester, ai, onOpenChat: () => opened++);
        expect(node('kapy-ai-page-chat-c'), isSemantics(hasTapAction: true));
        await press('kapy-ai-page-chat-c');
        expect(ai.calls, ['openChat:c']);
        expect(opened, 1);

        await press('kapy-ai-page-new-chat');
        expect(find.byKey(const ValueKey('kapy-ai-page-new')), findsOneWidget);
        semantics.dispose();
      },
    );
  }

  testWidgets('a tap anywhere on the ask card puts the cursor in its field', (
    tester,
  ) async {
    await _pump(tester, _ai());
    final card = tester.getRect(find.byKey(const ValueKey('kapy-ai-page-ask')));
    expect(card.height, greaterThanOrEqualTo(44));
    await tester.tapAt(card.bottomCenter - const Offset(0, 6));
    await tester.pump();
    final field = find.byKey(const ValueKey('kapy-ai-page-field'));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
  });

  testWidgets('a tap anywhere on the search well puts the cursor in it', (
    tester,
  ) async {
    await _pump(tester, _ai());
    final well = tester.getRect(
      find.byKey(const ValueKey('sidebar-search-box')),
    );
    await tester.tapAt(well.centerLeft + const Offset(6, 0));
    await tester.pump();
    final field = find.byKey(const ValueKey('kapy-ai-page-search'));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
  });

  testWidgets('at twice the text size, a chat row grows with its title', (
    tester,
  ) async {
    await _pump(tester, _ai(), textScale: 2);
    final row = tester.getRect(
      find.byKey(const ValueKey('kapy-ai-page-chat-a')),
    );
    final title = tester.getRect(find.text('What is left on Call with Arjun'));
    expect(title.top, greaterThanOrEqualTo(row.top));
    expect(title.bottom, lessThanOrEqualTo(row.bottom));
  });

  for (final (name, size) in [
    ('iPhone', Size(393, 852)),
    ('small phone', Size(360, 640)),
  ]) {
    testWidgets('fits a $name at twice the text size', (tester) async {
      await _pump(tester, _ai(), textScale: 2, size: size);
      expect(tester.takeException(), isNull);
      await _pump(tester, _ai(chats: const []), textScale: 2, size: size);
      expect(tester.takeException(), isNull);
    });
  }

  group('the picker on a phone', () {
    List<String> pickerText(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('kapy-ai-picker')),
          matching: find.byType(Text),
        ),
      ))
        text.data!,
    ];

    Future<void> showPicker(
      WidgetTester tester,
      TargetPlatform platform,
      DeviceModelState device,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: KapyAiPicker(
                kapyAi: FakeKapyAi(
                  deviceState: device,
                  accountList: const [
                    KapyAccountState(
                      kind: KapyAccountKind.openRouter,
                      status: KapyAccountStatus.connected,
                      models: [FakeKapyAi.gemini],
                      detail: '4f2a',
                    ),
                  ],
                ),
                onPick: (_) {},
                onManageAccounts: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Android: "On this device" is said once, by its row', (
      tester,
    ) async {
      await showPicker(
        tester,
        TargetPlatform.android,
        const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeKapyAi.gemma,
          totalBytes: 2600000000,
          receivedBytes: 2600000000,
        ),
      );

      expect(pickerText(tester), [
        'On this device',
        'Answers stay on this phone · words only',
        'Kapy AI',
        'Kapy AI Cloud',
        'Part of Pro',
        'Your accounts',
        'Fast',
        'Quick answers and short notes',
        'Manage accounts…',
      ]);
    });

    testWidgets('iOS: Apple Intelligence keeps its heading', (tester) async {
      await showPicker(
        tester,
        TargetPlatform.iOS,
        const DeviceModelState(
          status: DeviceModelStatus.builtIn,
          model: FakeKapyAi.appleIntelligence,
        ),
      );

      expect(pickerText(tester), [
        'On this device',
        'Apple Intelligence',
        'Answers stay on this iPhone · words only',
        'Kapy AI',
        'Kapy AI Cloud',
        'Part of Pro',
        'Your accounts',
        'Fast',
        'Quick answers and short notes',
        'Manage accounts…',
      ]);
    });
  });

  group('goldens', () {
    for (final (name, scale, chats) in [
      ('1x', 1.0, _chats),
      ('2x', 2.0, _chats),
      ('empty', 1.0, const <KapyChat>[]),
    ]) {
      testWidgets('the page, dark, $name', (tester) async {
        await _pump(tester, _ai(chats: chats), textScale: scale);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/kapy_ai_page_dark_$name.png'),
        );
      });
    }
  });
}
