import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_pages.dart';
import 'package:kapy_notes/ai/post_text.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';
import 'fake_cli.dart';

final _usage = {
  'used': 3,
  'limit': 500,
  'remaining': 497,
  'resetsAt': testNow.add(const Duration(days: 14)).toUtc().toIso8601String(),
};

const _lisbon =
    'Lisbon trip\nFlew in on Friday with Meera. We walked up to the castle '
    'at sunset and ate grilled sardines by the river. The old tram was packed '
    'but worth it. Saturday was the tile museum, then a long lunch in Alfama '
    'that ran until the evening.';

const _day =
    'My day\nRan 5k after work, first run in a while. The team shipped the '
    'export fix before lunch.';

String _post(String title, String text, {String? another}) =>
    ':::page $title\n$text\n:::${another == null ? '' : '\nAnother post: $another'}';

/// The device's model, answering each request with the next reply.
class _Replies extends FakeDeviceModel {
  final List<String> replies = [];

  @override
  Future<String> answer(KapyModel model, AnswerRequest request) async {
    asked.add(request);
    return replies.isEmpty ? 'device answer' : replies.removeAt(0);
  }
}

void main() {
  late MemoryStore store;
  late List<http.Request> sent;
  late String Function() cloudSays;
  late _Replies device;

  setUp(() {
    store = MemoryStore();
    sent = [];
    cloudSays = () => 'cloud answer';
    device = _Replies();
  });

  Future<KapyAiController> build({
    List<Map<String, Object?>> more = const [],
  }) async {
    final notes = await notesWith([
      ...more,
      noteJson('day', _day),
      noteJson('trip', 'Lisbon trip\nflights booked, plumber Friday'),
      noteJson('hidden-day', 'My day\nA secret day', hidden: true),
      noteJson('empty-day', 'My day'),
      noteJson('lisbon', _lisbon),
      noteJson(
        'hidden-lisbon',
        _lisbon.replaceAll('Lisbon', 'Porto'),
        hidden: true,
      ),
    ], store: store);
    final ai = KapyAiController(
      store: store,
      notes: notes,
      library: McpLibrary(notes: notes, engine: CalcEngine.new),
      device: device,
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client: MockClient((request) async {
        sent.add(request);
        return request.url.path.endsWith('/ai/usage')
            ? http.Response(jsonEncode(_usage), 200)
            : http.Response(
                jsonEncode({'answer': cloudSays(), 'usage': _usage}),
                200,
              );
      }),
      secrets: InMemorySecureStore(),
      codex: FakeLocalTool(KapyAccountKind.codex),
      claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
      environment: const {},
      toolHelper: FakeToolHelper(answers: false),
    );
    addTearDown(ai.dispose);
    return ai;
  }

  List<Map<String, Object?>> asked() => [
    for (final request in sent)
      if (request.url.path.contains('/ai/answer'))
        jsonDecode(request.body) as Map<String, Object?>,
  ];

  Future<void> makePost(KapyAiController ai, {PostNetwork? network}) async {
    await ai.makePost('day', network: network);
    if (ai.pending != null) await ai.proceed();
  }

  String draftOf(KapyChat chat) =>
      answerBlocks(chat.messages.last.text).whereType<AnswerPage>().first.id!;

  test('starts from a My day with words in it, or any note with enough of '
      'them, never a hidden one', () async {
    final ai = await build();
    expect(ai.canMakePost('day'), isTrue);
    expect(ai.canMakePost('lisbon'), isTrue, reason: 'enough words');
    expect(ai.canMakePost('trip'), isFalse, reason: 'too few words');
    expect(ai.canMakePost('hidden-lisbon'), isFalse);
    expect(ai.canMakePost('hidden-day'), isFalse);
    expect(ai.canMakePost('empty-day'), isFalse);
    expect(ai.canMakePost('gone'), isFalse);
    await ai.makePost('hidden-day');
    expect(asked(), isEmpty);
  });

  test('sends that day alone, rich, with its network, and nothing else: no '
      'memories, search or lookups', () async {
    final ai = await build();
    expect(ai.postsMade, isFalse);
    expect(ai.postNetwork, PostNetwork.linkedin);
    cloudSays = () => _post(
      'Post for LinkedIn',
      'Ran 5k after work, first run in a while.',
      another: 'the export fix',
    );
    await makePost(ai);
    final body = asked().single;
    expect(body['question'], postQuestion);
    expect(body['post'], 'linkedin');
    expect(body['rich'], 1);
    for (final key in [
      'webSearch',
      'searchFor',
      'lookups',
      'library',
      'rememberCheck',
    ]) {
      expect(body.containsKey(key), isFalse, reason: key);
    }
    final notes = (body['notes']! as List).cast<Map<String, Object?>>();
    expect(notes.map((note) => note['text']), [contains('Ran 5k')]);
    expect(jsonEncode(body), isNot(contains('Lisbon')));
    expect(ai.postsMade, isTrue);
    expect(ai.takePostAsked()?.chatId, ai.current!.id);
    expect(ai.takePostAsked(), isNull, reason: 'once');

    final chat = ai.current!;
    final draft = draftOf(chat);
    final written = ai.takePostWritten();
    expect(written?.draftId, draft);
    final versions = draftVersions(chat.messages, draft);
    expect(versions.single.network, PostNetwork.linkedin);
    expect(ai.postSources(chat, draft), ['day']);
    expect(ai.postFromDay(chat, draft), isTrue);
    expect(ai.postNoteText(chat, draft), _day);
    expect(anotherPostIn(chat.messages.last.text), 'the export fix');
  });

  test('another network writes the next version and is remembered; one '
      'written already comes back without asking', () async {
    final ai = await build();
    cloudSays = () =>
        _post('Post for LinkedIn', 'Ran 5k after work, first run in a while.');
    await makePost(ai);
    final chat = ai.current!;
    final draft = draftOf(chat);

    cloudSays = () => _post('Post for X', 'Ran 5k after work.');
    await ai.writePostFor(ai.current!, draft, PostNetwork.x);
    expect(asked(), hasLength(2));
    expect(asked().last['post'], 'x');
    expect(asked().last['question'], postNetworkQuestion(PostNetwork.x));
    expect(ai.postNetwork, PostNetwork.x);
    expect(postVersion(ai.current!.messages, draft, PostNetwork.x), isNotNull);
    expect(ai.takePostWritten(), isNotNull, reason: 'the first');
    expect(ai.takePostWritten(), isNull, reason: 'a version is no new post');

    await ai.writePostFor(ai.current!, draft, PostNetwork.linkedin);
    expect(asked(), hasLength(2), reason: 'free, with no call');
  });

  test(
    'Another post asks for that story only when it traces to the note',
    () async {
      final ai = await build();
      cloudSays = () => _post(
        'Post for LinkedIn',
        'Ran 5k after work, first run in a while.',
        another: 'the export fix',
      );
      await makePost(ai);
      final draft = draftOf(ai.current!);

      await ai.makeAnotherPost(ai.current!, draft, 'a big funding round');
      expect(asked(), hasLength(1));

      cloudSays = () =>
          _post('Post for LinkedIn', 'The team shipped the export fix.');
      await ai.makeAnotherPost(ai.current!, draft, 'the export fix');
      expect(asked(), hasLength(2));
      expect(asked().last['question'], postStoryQuestion('the export fix'));
      expect(asked().last['post'], 'linkedin');
    },
  );

  group('a sentence its note never said', () {
    const said = 'Ran 5k after work, first run in a while.';
    const added = 'We raised a big funding round from investors.';

    String postText(KapyAiController ai) => ai.current!.messages.last.text;

    test("on the device's model, is asked again once, and a rewrite the "
        'note holds takes its place', () async {
      final ai = await build();
      ai.defaultModel = FakeDeviceModel.apple;
      device.replies.addAll([
        _post('Post for LinkedIn', '$said $added'),
        'The team shipped the export fix before lunch.',
      ]);
      await makePost(ai);
      expect(device.asked, hasLength(2));
      expect(device.asked.first.post, PostNetwork.linkedin);
      expect(device.asked.last.ownInstructions, reaskInstructions);
      expect(device.asked.last.question, contains(added));
      expect(device.asked.last.post, isNull);
      expect(postText(ai), contains(said));
      expect(postText(ai), contains('The team shipped the export fix'));
      expect(postText(ai), isNot(contains('funding')));
    });

    test('a rewrite that still adds is not taken, and the sentence stays '
        'for the draft to mark', () async {
      final ai = await build();
      ai.defaultModel = FakeDeviceModel.apple;
      device.replies.addAll([
        _post('Post for LinkedIn', '$said $added'),
        'We closed a huge seed deal with new investors.',
      ]);
      await makePost(ai);
      expect(device.asked, hasLength(2), reason: 'once, never again');
      expect(postText(ai), contains(added));
    });

    test('on Kapy AI Cloud, is marked at once: its server has no free '
        're-ask yet', () async {
      expect(postReaskOnCloud, isFalse);
      final ai = await build();
      cloudSays = () => _post('Post for LinkedIn', '$said $added');
      await makePost(ai);
      expect(asked(), hasLength(1));
      expect(postText(ai), contains(added));
    });
  });

  group('a dash used as a pause', () {
    String postText(KapyAiController ai) => ai.current!.messages.last.text;

    test("never reaches a post the device's model writes, on Apple "
        'Intelligence or Gemma, nor a thin day\'s question', () async {
      final ai = await build();
      ai.defaultModel = FakeDeviceModel.apple;
      device.replies.add(
        _post(
          'Post for LinkedIn',
          'Ran 5k after work — first run in a while.\nThe team shipped the '
              'export fix before lunch.',
        ),
      );
      await makePost(ai);
      expect(device.asked, hasLength(1));
      expect(
        postText(ai),
        contains('Ran 5k after work, first run in a while.'),
      );
      expect(postText(ai), isNot(contains('—')));

      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeDeviceModel.gemma,
        ),
      );
      ai.defaultModel = FakeDeviceModel.gemma;
      device.replies.add('What made the run – the first in a while – good?');
      await makePost(ai, network: PostNetwork.x);
      expect(device.asked, hasLength(2));
      expect(postText(ai), 'What made the run, the first in a while, good?');
    });

    test("follows the note's capitals: a note written all in lower case "
        "gets a post in lower case on the device's model", () async {
      final ai = await build(
        more: [
          noteJson(
            'cutover',
            'cutover\nwindow planned for 14h. actual: 40 min. rehearsed it 3x '
                "on a copy of prod last week, that's why. finished the "
                'warehouse migration for a logistics client. next one is the '
                'billing cutover in january, same plan.',
          ),
        ],
      );
      ai.defaultModel = FakeDeviceModel.apple;
      device.replies.add(
        _post(
          'Post for X',
          'Window planned for 14h. Actual: 40 min.\nI rehearsed it 3x — '
              "That's why.",
        ),
      );
      await ai.makePost('cutover', network: PostNetwork.x);
      if (ai.pending != null) await ai.proceed();
      expect(
        postText(ai),
        contains(
          "window planned for 14h. actual: 40 min.\ni rehearsed it 3x, "
          "that's why.",
        ),
      );
    });

    test("comes out as the device's model writes, piece by piece", () async {
      final ai = await build();
      ai.defaultModel = FakeDeviceModel.apple;
      final writing = device.writing = StreamController<String>();
      final asking = makePost(ai);
      await pumpEventQueue();
      for (final piece in [
        ':::page Post for LinkedIn\nRan 5k after work ',
        '—',
        ' first run in a while.\n:::',
      ]) {
        writing.add(piece);
        await pumpEventQueue();
      }
      await writing.close();
      await asking;
      expect(
        postText(ai),
        contains('Ran 5k after work, first run in a while.'),
      );
    });
  });

  test('a thin day is one question, with no draft to open', () async {
    final ai = await build();
    cloudSays = () => 'What made the run feel good?';
    await makePost(ai);
    expect(asked().single['post'], 'linkedin');
    expect(ai.takePostWritten(), isNull);
    expect(ai.current!.messages.last.text, 'What made the run feel good?');
  });

  test('"make a post from my day" typed asks for today\'s My day', () async {
    final ai = await build();
    cloudSays = () =>
        _post('Post for LinkedIn', 'Ran 5k after work, first run in a while.');
    await ai.ask('Make a post from my day');
    if (ai.pending != null) await ai.proceed();
    expect(asked().single['post'], 'linkedin');
    expect(
      asked().single['question'],
      'Make a post from my day',
      reason: 'in their own words',
    );
    final notes = (asked().single['notes']! as List).cast<Map>();
    expect(notes.map((note) => note['text']), [contains('Ran 5k')]);
  });

  group('from any note', () {
    List<Map> notesSent() =>
        (asked().last['notes']! as List).cast<Map<String, Object?>>();

    test("Make a post on an ordinary note is called after it, and asks "
        '"Make a post from this note."', () async {
      final ai = await build();
      cloudSays = () =>
          _post('Post for LinkedIn', 'We walked up to the castle at sunset.');
      await ai.makePost('lisbon');
      if (ai.pending != null) await ai.proceed();
      expect(asked().single['question'], postNoteQuestion);
      expect(asked().single['post'], 'linkedin');
      expect(notesSent().map((note) => note['text']), [contains('sardines')]);
      final chat = ai.current!;
      final draft = draftOf(chat);
      expect(latestDraft(chat.messages, draft)!.title, 'Post from Lisbon trip');
      expect(ai.postSources(chat, draft), ['lisbon']);
      expect(ai.postFromDay(chat, draft), isFalse);
      expect(ai.postNoteText(chat, draft), contains('sardines'));
    });

    test('asked in a chat about the open note, it is made from that note '
        'alone, for the network named', () async {
      final ai = await build();
      cloudSays = () =>
          _post('Post for X', 'The old tram was packed but worth it.');
      await ai.ask('Turn this into a tweet', onScreen: 'lisbon');
      if (ai.pending != null) await ai.proceed();
      expect(asked().single['post'], 'x');
      expect(asked().single['question'], 'Turn this into a tweet');
      expect(notesSent().map((note) => note['text']), [contains('sardines')]);
      expect(jsonEncode(asked().single), isNot(contains('Ran 5k')));
      expect(ai.postNetwork, PostNetwork.x);
      final draft = draftOf(ai.current!);
      expect(
        latestDraft(ai.current!.messages, draft)!.title,
        'Post from Lisbon trip',
      );
    });

    test('a name the question asks to thank is theirs: the device is not '
        'asked again, and the draft marks nothing', () async {
      final ai = await build();
      ai.defaultModel = FakeDeviceModel.apple;
      device.replies.add(
        _post(
          'Post for X',
          'The old tram was packed but worth it. Thank you, Kavya.',
        ),
      );
      await ai.ask(
        'Turn this into a tweet and thank Kavya',
        onScreen: 'lisbon',
      );
      if (ai.pending != null) await ai.proceed();
      expect(device.asked, hasLength(1), reason: 'no re-ask');
      final draft = draftOf(ai.current!);
      expect(
        postAskedOf(ai.current!.messages, draft),
        'Turn this into a tweet and thank Kavya',
      );
      expect(
        claimsNotInNote(
          latestDraft(ai.current!.messages, draft)!.text,
          '${ai.postNoteText(ai.current!, draft)}\n\n'
          '${postAskedOf(ai.current!.messages, draft)}',
        ),
        isEmpty,
      );
      expect(
        claimsNotInNote(
          'Thank you, Kavya.',
          ai.postNoteText(ai.current!, draft)!,
        ),
        hasLength(1),
        reason: 'the note alone never named her',
      );
    });

    test(
      'asked about something, it is made from the notes Kapy AI finds',
      () async {
        final ai = await build();
        cloudSays = () =>
            _post('Post for X', 'Ate grilled sardines by the river.');
        await ai.ask('write a tweet about the Lisbon trip');
        if (ai.pending != null) await ai.proceed();
        expect(asked().single['post'], 'x');
        expect(
          notesSent().map((note) => note['text']),
          contains(contains('sardines')),
        );
        expect(jsonEncode(asked().single), isNot(contains('Ran 5k')));
        final draft = draftOf(ai.current!);
        expect(ai.postSources(ai.current!, draft), contains('lisbon'));
      },
    );

    test('a hidden note is never posted from, even asked in words: the '
        'question is no post, and the note is never sent', () async {
      final ai = await build();
      await ai.ask('Turn this into a LinkedIn post', onScreen: 'hidden-lisbon');
      if (ai.pending != null) await ai.proceed();
      for (final body in asked()) {
        expect(body.containsKey('post'), isFalse);
        expect(jsonEncode(body), isNot(contains('Porto')));
      }
      expect(ai.takePostWritten(), isNull);
    });

    test('posting a letter is no post', () async {
      final ai = await build();
      await ai.ask('Remind me to post the letter to Ravi');
      if (ai.pending != null) await ai.proceed();
      expect([
        for (final body in asked()) body.containsKey('post'),
      ], everyElement(isFalse));
    });

    test('Another post from a note asks of that note', () async {
      final ai = await build();
      cloudSays = () => _post(
        'Post for LinkedIn',
        'We walked up to the castle at sunset.',
        another: 'the tile museum',
      );
      await ai.makePost('lisbon');
      if (ai.pending != null) await ai.proceed();
      final draft = draftOf(ai.current!);
      cloudSays = () =>
          _post('Post for LinkedIn', 'Saturday was the tile museum.');
      await ai.makeAnotherPost(ai.current!, draft, 'the tile museum');
      expect(asked(), hasLength(2));
      expect(
        asked().last['question'],
        postStoryQuestion('the tile museum', day: false),
      );
    });
  });
}
