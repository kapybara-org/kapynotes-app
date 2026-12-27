import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_chats_column.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// Kapy AI's chats in the regular layout's list column, on their own, the
/// way the rail mounts them.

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

Future<void> _pump(
  WidgetTester tester,
  FakeKapyAi ai, {
  VoidCallback? onOpenChat,
  VoidCallback? onNewChat,
  double textScale = 1,
  Size size = const Size(320, 760),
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
          padding: const EdgeInsets.only(top: 24),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: KapyAiChatsColumn(
            kapyAi: ai,
            onOpenChat: onOpenChat ?? () {},
            onNewChat: onNewChat ?? () {},
            now: () => _now,
          ),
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

  testWidgets('heads it with its name and New chat, then search', (
    tester,
  ) async {
    var started = 0;
    await _pump(tester, _ai(), onNewChat: () => started++);
    final title = find.byKey(const ValueKey('phone-list-title'));
    expect(tester.widget<Text>(title).data, 'Kapy AI');
    final newChat = find.byKey(const ValueKey('kapy-ai-page-new-chat'));
    expect(tester.getSize(newChat).height, 44);
    expect(find.byKey(const ValueKey('sidebar-search-box')), findsOneWidget);
    expect(find.text('Search chats'), findsOneWidget);
    await tester.tap(newChat);
    expect(started, 1);
  });

  testWidgets('with no chats yet it has one line and no search', (
    tester,
  ) async {
    await _pump(tester, _ai(chats: const []));
    expect(find.byKey(const ValueKey('kapy-ai-page-new')), findsOneWidget);
    expect(find.text('Ask about anything in your notes'), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-search-box')), findsNothing);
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
        var started = 0;
        await _pump(
          tester,
          ai,
          onOpenChat: () => opened++,
          onNewChat: () => started++,
        );
        expect(node('kapy-ai-page-chat-c'), isSemantics(hasTapAction: true));
        await press('kapy-ai-page-chat-c');
        expect(ai.calls, ['openChat:c']);
        expect(opened, 1);

        await press('kapy-ai-page-new-chat');
        expect(started, 1);
        semantics.dispose();
      },
    );
  }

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
    ('tablet column', Size(320, 760)),
    ('narrow column', Size(280, 600)),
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
      testWidgets('the chats, dark, $name', (tester) async {
        await _pump(tester, _ai(chats: chats), textScale: scale);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/kapy_ai_chats_column_dark_$name.png'),
        );
      });
    }
  });
}
