import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_store.dart';
import 'package:kapy_notes/ai/kapy_chat_records.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/editor/change_wash.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_change.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_conversation.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_web.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/ai_fakes.dart' show MemoryStore;
import 'fake_kapy_ai.dart';

/// Kapy AI searching the web, as the panel shows it (W1–W5).

const _pena = 'Pena Palace opening hours Monday';

KapyMessage _answer({KapyWeb? web, KapyAct? act}) => KapyMessage(
  id: 'a1',
  role: KapyRole.assistant,
  text: 'Yes.',
  at: DateTime(2027, 1, 8),
  model: KapyModel.cloud,
  web: web,
  act: act,
);

void main() {
  late FakeKapyAi ai;
  late List<Uri> launched;

  setUp(() {
    ai = FakeKapyAi(pro: true);
    launched = [];
  });

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(child: SizedBox(width: 360, child: child)),
      ),
    ),
  );

  Widget footer(KapyMessage message) => KapyWebFooter(
    kapyAi: ai,
    message: message,
    launch: (uri) async => launched.add(uri),
  );

  group('before the first search', () {
    Widget notice({bool change = false, bool compact = false}) => KapyAiNotice(
      kapyAi: ai,
      pending: KapyWebSearchAsk(const [
        _pena,
        'Pena Palace tickets',
      ], change: change),
      compact: compact,
      onPickAnother: () {},
      onManageAccounts: () {},
    );

    testWidgets('says the words that would go, where, and what it costs, '
        'word for word', (tester) async {
      await pump(tester, notice());
      expect(find.text('Search the web for this?'), findsOneWidget);
      expect(
        find.text(
          'Kapy would search for “$_pena” and “Pena Palace tickets”. Only '
          'those words go to a web search service, which doesn’t keep them. '
          'Your notes never do. Searching adds 2 credits, however many '
          'searches it takes.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('Answer without searching'), findsOneWidget);
      expect(
        find.text(
          'Kapy asks once on this device. You can turn searching off in '
          'Settings › Kapy AI.',
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is KapyIcon &&
              identical(w.icon, KapyIcons.globalSearchOutlined),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Search'));
      await tester.tap(find.text('Answer without searching'));
      expect(ai.calls, ['proceed', 'answerWithoutSearching']);
    });

    Widget noteWords(List<String> fromNotes, {bool first = false}) =>
        KapyAiNotice(
          kapyAi: ai,
          pending: KapyWebSearchAsk(
            const ['Bombay Canteen opening hours Friday'],
            fromNotes: fromNotes,
            agreed: 'mark',
            first: first,
          ),
          onPickAnother: () {},
          onManageAccounts: () {},
        );

    testWidgets('words from the notes get their own card, word for word, '
        'with Search and Answer without searching', (tester) async {
      await pump(tester, noteWords(['Bombay Canteen']));
      expect(find.text('Search with words from your notes?'), findsOneWidget);
      expect(find.text('Search the web for this?'), findsNothing);
      expect(
        find.text(
          'Kapy would search for “Bombay Canteen opening hours Friday”. '
          '“Bombay Canteen” is from your notes. Only these words go to the '
          'web search, which doesn’t keep them. Searching adds 2 credits.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text('Kapy asks every time a search needs words from your notes.'),
        findsOneWidget,
      );
      expect(find.textContaining('Kapy asks once'), findsNothing);
      expect(find.text('Not now'), findsNothing);
      await tester.tap(find.text('Search'));
      await tester.tap(find.text('Answer without searching'));
      expect(ai.calls, ['proceed', 'answerWithoutSearching']);
    });

    testWidgets('several words from the notes are named together', (
      tester,
    ) async {
      await pump(tester, noteWords(['Bombay Canteen', 'Meera']));
      expect(
        find.text(
          'Kapy would search for “Bombay Canteen opening hours Friday”. '
          '“Bombay Canteen” and “Meera” are from your notes. Only these words '
          'go to the web search, which doesn’t keep them. Searching adds 2 '
          'credits.',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('on the first search too, only this card shows, with the '
        'first search line under its own', (tester) async {
      await pump(tester, noteWords(['Bombay Canteen'], first: true));
      expect(find.byKey(const ValueKey('kapy-ai-web-notice')), findsOneWidget);
      expect(find.text('Search with words from your notes?'), findsOneWidget);
      expect(find.text('Search the web for this?'), findsNothing);
      const every =
          'Kapy asks every time a search needs words from your notes.';
      const once =
          'Kapy asks once on this device. You can turn searching off in '
          'Settings › Kapy AI.';
      expect(find.text(every), findsOneWidget);
      expect(find.text(once), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(once)).dy,
        greaterThan(tester.getTopLeft(find.text(every)).dy),
      );
    });

    testWidgets('for a change, words from the notes say Change without '
        'searching', (tester) async {
      await pump(
        tester,
        KapyAiNotice(
          kapyAi: ai,
          pending: const KapyWebSearchAsk(
            ['Bombay Canteen opening hours Friday'],
            fromNotes: ['Bombay Canteen'],
            change: true,
          ),
          onPickAnother: () {},
          onManageAccounts: () {},
        ),
      );
      expect(find.text('Change without searching'), findsOneWidget);
      expect(find.text('Answer without searching'), findsNothing);
    });

    testWidgets('for a change, the other way is Change without searching', (
      tester,
    ) async {
      await pump(tester, notice(change: true, compact: true));
      expect(find.text('Change without searching'), findsOneWidget);
      expect(find.text('Answer without searching'), findsNothing);
    });
  });

  testWidgets('while it searches: a spinner for the search running, a tick '
      'for one done', (tester) async {
    await pump(
      tester,
      const KapySearchingLines([
        (words: 'Portugal Schengen visa Indian citizens', done: true),
        (words: 'Schengen visa documents VFS India', done: false),
      ]),
    );
    expect(
      find.text(
        'Searched the web for “Portugal Schengen visa Indian citizens”',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Searching the web for “Schengen visa documents VFS India”',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('kapy-ai-searching-spin')),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(CircularProgressIndicator)).width, 11);
  });

  group('under an answer', () {
    testWidgets('the words it searched for, then each site by its name, '
        'opening its page', (tester) async {
      await pump(
        tester,
        footer(
          _answer(
            web: const KapyWeb(
              status: KapyWebStatus.searched,
              words: [_pena],
              sources: [
                (url: 'https://www.parquesdesintra.pt/en/', title: 'Parques'),
                (url: 'https://visitportugal.com/x', title: 'Visit'),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Searched the web for “$_pena”'), findsOneWidget);
      expect(find.text('Sources'), findsOneWidget);
      expect(find.text('parquesdesintra.pt'), findsOneWidget);
      await tester.tap(find.text('visitportugal.com'));
      expect(launched, [Uri.parse('https://visitportugal.com/x')]);
    });

    testWidgets('nothing found says so, with no sources', (tester) async {
      await pump(
        tester,
        footer(
          _answer(
            web: const KapyWeb(
              status: KapyWebStatus.searched,
              words: ['Clube de Fado tickets 3 March 2027'],
            ),
          ),
        ),
      );
      expect(
        find.text(
          'Searched the web for “Clube de Fado tickets 3 March 2027”. Nothing '
          'found.',
        ),
        findsOneWidget,
      );
      expect(find.text('Sources'), findsNothing);
    });

    testWidgets('searching off offers Turn on, which turns it on and goes', (
      tester,
    ) async {
      ai.webSearch = false;
      ai.calls.clear();
      final message = _answer(
        web: const KapyWeb(status: KapyWebStatus.off, words: [_pena]),
      );
      await pump(
        tester,
        ListenableBuilder(listenable: ai, builder: (_, _) => footer(message)),
      );
      expect(
        find.textContaining('Searching the web is off.', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Turn on'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is KapyIcon && identical(w.icon, KapyIcons.globeOffOutlined),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('kapy-ai-web-turn-on')));
      await tester.pump();
      expect(ai.calls, ['webSearch:true']);
      expect(find.textContaining('Searching the web is off'), findsNothing);
    });

    testWidgets('too few credits says when more come, from the real reset '
        'date', (tester) async {
      ai.set(
        cloudUsage: CloudUsage(
          remaining: 1,
          limit: 500,
          resetsAt: DateTime(2027, 2),
        ),
      );
      final message = _answer(
        web: const KapyWeb(status: KapyWebStatus.credits),
      );
      await pump(tester, footer(message));
      expect(
        find.text(
          'Not enough credits left to search the web. More come on 1 '
          'February.',
        ),
        findsOneWidget,
      );
      expect(
        KapyWebFooter.creditsLine(null),
        'Not enough credits left to search the web.',
      );
    });

    testWidgets('an answer that wanted no search shows nothing', (
      tester,
    ) async {
      expect(KapyWebFooter.shows(ai, _answer()), isFalse);
      await pump(tester, footer(_answer()));
      expect(find.byKey(const ValueKey('kapy-ai-web')), findsNothing);
    });
  });

  testWidgets('a change that searched says so on its card, with its sites', (
    tester,
  ) async {
    ai.undoable.add('a1');
    await pump(
      tester,
      KapyAiChange(
        kapyAi: ai,
        message: _answer(
          act: const KapyAct(
            status: KapyActStatus.applied,
            added: 5,
            noteId: 'lisbon',
            sources: [
              'https://www.vfsglobal.com/',
              'https://vistos.mne.gov.pt/',
            ],
          ),
          web: const KapyWeb(
            status: KapyWebStatus.searched,
            words: [
              'Portugal Schengen visa Indian citizens',
              'Schengen visa documents VFS India',
            ],
          ),
        ),
        noteOf: (_) => null,
        onOpenNote: (_) {},
        launch: (uri) async => launched.add(uri),
      ),
    );
    expect(find.text('Added a section'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(
      find.text(
        'Searched the web for “Portugal Schengen visa Indian citizens” and '
        '“Schengen visa documents VFS India”',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('vistos.mne.gov.pt'));
    expect(launched, [Uri.parse('https://vistos.mne.gov.pt/')]);
  });

  test('closing Kapy AI lets go of a held mark, and only a held one', () {
    final panel = KapyAiPanelController()..open();
    addTearDown(panel.dispose);
    ChangeWash.show('n', 'body', const [TextRange(start: 0, end: 4)]);
    panel.close();
    expect(ChangeWash.latest.value, isNotNull);
    panel.open();
    ChangeWash.show('n', 'body', const [
      TextRange(start: 0, end: 4),
    ], hold: true);
    panel.close();
    expect(ChangeWash.latest.value, isNull);
  });

  group('kept with the chat', () {
    const web = KapyWeb(
      status: KapyWebStatus.searched,
      words: [_pena],
      sources: [(url: 'https://www.parquesdesintra.pt/', title: 'Parques')],
    );
    KapyChat chatWith(KapyMessage message) => KapyChat(
      id: 'c',
      title: 'Pena',
      createdAt: DateTime(2027),
      updatedAt: DateTime(2027),
      model: KapyModel.cloud,
      messages: [message],
    );

    test('on this device, a reopened chat still has its search', () {
      final back = chatFromJson(
        jsonDecode(jsonEncode(chatToJson(chatWith(_answer(web: web))))),
      )!;
      expect(back.messages.single.web, web);
    });

    test('through sync, and a record from before searching reads as a '
        'plain answer', () {
      final parts = chatMessageParts('c', _answer(web: web));
      final back = chatMessageOf([
        for (final part in parts)
          ChatMessagePart.fromPayload(
            jsonDecode(jsonEncode(part.toPayload())),
          )!,
      ])!;
      expect(back.web, web);

      final old = parts.first.toPayload()..remove('web');
      expect(ChatMessagePart.fromPayload(old)!.web, isNull);
      expect(KapyWeb.fromJson({'status': 'searched'}), isNull);
      expect(
        KapyWeb.fromJson({
          'status': 'later',
          'words': ['x'],
        }),
        isNull,
      );
    });

    test('a search with long pages keeps its words and what fits', () {
      final long = KapyWeb(
        status: KapyWebStatus.searched,
        words: const [_pena, 'Pena Palace tickets'],
        sources: [
          for (var i = 0; i < 10; i++)
            (
              url: 'https://example.org/${'p' * 300}$i',
              title: 'T' * KapyWeb.titleChars,
            ),
        ],
      );
      final parts = chatMessageParts('c', _answer(web: long));
      for (final part in parts) {
        expect(
          utf8.encode(jsonEncode(part.toPayload())).length,
          lessThanOrEqualTo(chatPayloadMax),
        );
      }
      final back = chatMessageOf([
        for (final part in parts)
          ChatMessagePart.fromPayload(
            jsonDecode(jsonEncode(part.toPayload())),
          )!,
      ])!;
      expect(back.web!.words, long.words);
      expect(back.web!.sources.length, lessThan(10));
      expect(back.text, 'Yes.');
    });
  });

  test('the words and sites as the panel says them', () {
    expect(kapySearchWords(const ['a', 'b']), '“a” and “b”');
    expect(kapySite('https://www.timeout.com/lisbon'), 'timeout.com');
  });

  test('the switch is on until turned off, and the agreement is kept, on '
      'this device', () {
    final local = MemoryStore();
    final store = KapyAiStore(local);
    expect(store.webSearch, isTrue);
    expect(store.webSearchAgreed, isFalse);
    store
      ..webSearch = false
      ..webSearchAgreed = true;
    final again = KapyAiStore(local);
    expect(again.webSearch, isFalse);
    expect(again.webSearchAgreed, isTrue);
  });
}
