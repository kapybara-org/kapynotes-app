import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_store.dart';
import 'package:kapy_notes/ai/kapy_chat_book.dart';
import 'package:kapy_notes/ai/kapy_chat_records.dart';
import 'package:kapy_notes/recaps/recap_period.dart';

import 'ai_fakes.dart';

KapyMessage _message(String text, {List<KapyNoteRef> read = const []}) =>
    KapyMessage(
      id: '0195f0d0-bbbb-4ccc-8ddd-eeeeeeeeeeee',
      role: KapyRole.assistant,
      text: text,
      at: DateTime.utc(2026, 11, 17, 10),
      read: read,
      matching: read.length,
      model: KapyModel.cloud,
    );

const _chatId = '0195f0d0-aaaa-4bbb-8ccc-dddddddddddd';

int _bytes(ChatMessagePart part) =>
    utf8.encode(jsonEncode(part.toPayload())).length;

void main() {
  group('a message as parts', () {
    test('short text is one part carrying everything', () {
      final parts = chatMessageParts(_chatId, _message('Flights.'));
      expect(parts, hasLength(1));
      expect(parts.single.parts, 1);
      expect(parts.single.role, KapyRole.assistant);
      expect(chatMessageOf(parts)!.text, 'Flights.');
    });

    test('how many of the notes read were the recent ones goes with it, '
        'and a record from before reads as none', () {
      final message = KapyMessage(
        id: '0195f0d0-bbbb-4ccc-8ddd-eeeeeeeeeeee',
        role: KapyRole.assistant,
        text: 'You shipped the beta.',
        at: DateTime.utc(2026, 11, 17, 10),
        latest: 6,
        model: KapyModel.cloud,
      );
      final part = chatMessageParts(_chatId, message).single;
      final again = ChatMessagePart.fromPayload(
        jsonDecode(jsonEncode(part.toPayload())) as Map<String, Object?>,
      )!;
      expect(chatMessageOf([again])!.latest, 6);
      final before = part.toPayload()..remove('latest');
      expect(chatMessageOf([ChatMessagePart.fromPayload(before)!])!.latest, 0);
    });

    test('whether Kapy AI Cloud looked the notes up itself goes with it, '
        'and a record from before reads as not', () {
      final message = KapyMessage(
        id: '0195f0d0-bbbb-4ccc-8ddd-eeeeeeeeeeee',
        role: KapyRole.assistant,
        text: 'On 31 August 2027.',
        at: DateTime.utc(2026, 11, 17, 10),
        looked: true,
        model: KapyModel.cloud,
      );
      final part = chatMessageParts(_chatId, message).single;
      final again = ChatMessagePart.fromPayload(
        jsonDecode(jsonEncode(part.toPayload())) as Map<String, Object?>,
      )!;
      expect(chatMessageOf([again])!.looked, isTrue);
      final before = part.toPayload()..remove('looked');
      expect(
        chatMessageOf([ChatMessagePart.fromPayload(before)!])!.looked,
        isFalse,
      );
      expect(
        chatMessageParts(
          _chatId,
          _message('Flights.'),
        ).single.toPayload().containsKey('looked'),
        isFalse,
      );
    });

    test('an empty answer is still a part', () {
      final parts = chatMessageParts(_chatId, _message(''));
      expect(parts, hasLength(1));
      expect(chatMessageOf(parts)!.text, '');
    });

    test(
      'whatever the text holds, every part fits a record, and they read back whole',
      () {
        final random = Random(7);
        const pieces = [
          'a',
          'é',
          '日本語',
          '😀',
          '\n',
          '"',
          r'\',
          '\t',
          '\u0001',
          ' ',
          'word ',
        ];
        for (var round = 0; round < 40; round++) {
          final text = [
            for (var i = 0; i < random.nextInt(9000); i++)
              pieces[random.nextInt(pieces.length)],
          ].join();
          final parts = chatMessageParts(_chatId, _message(text));
          expect(parts.length, lessThanOrEqualTo(chatMessagePartsMax));
          for (final part in parts) {
            expect(
              _bytes(part),
              lessThanOrEqualTo(chatPayloadMax),
              reason: '$round',
            );
          }
          final back = chatMessageOf(parts)!.text;
          expect(back, text, reason: 'round $round');
          final shuffled = [...parts]..shuffle(random);
          expect(chatMessageOf(shuffled)!.text, text);
        }
      },
    );

    test('a part carries only what its own record needs', () {
      final parts = chatMessageParts(_chatId, _message('z' * 9000));
      expect(parts.length, greaterThan(2));
      expect(parts.first.toPayload(), contains('role'));
      for (final part in parts.skip(1)) {
        expect(part.toPayload().keys, isNot(contains('role')));
        expect(part.toPayload().keys, isNot(contains('read')));
      }
    });

    test(
      'notes it read are dropped from the end rather than crowd out the text',
      () {
        final read = [
          for (var i = 0; i < 30; i++)
            KapyNoteRef(
              noteId: 'note-$i-${'n' * 40}',
              title: 'T' * 400,
              edited: DateTime.utc(2026, 11, 1),
            ),
        ];
        final parts = chatMessageParts(
          _chatId,
          _message('Short answer', read: read),
        );
        expect(parts, hasLength(1));
        expect(_bytes(parts.single), lessThanOrEqualTo(chatPayloadMax));
        expect(parts.single.read, isNotEmpty);
        expect(parts.single.read.length, lessThan(30));
        expect(parts.single.read.first.noteId, startsWith('note-0-'));
        expect(parts.single.text, 'Short answer');
      },
    );

    test('a note it read goes as its id and edit time, never its title', () {
      final read = [
        KapyNoteRef(
          noteId: 'n1',
          title: 'Therapy',
          edited: DateTime.utc(2026, 11, 1),
        ),
        KapyNoteRef(
          noteId: 'n2',
          title: 'Trip',
          edited: DateTime.utc(2026, 11, 2),
        ),
      ];
      final parts = chatMessageParts(_chatId, _message('x', read: read));
      expect(
        [for (final n in parts.single.read) (n.noteId, n.title, n.edited)],
        [
          ('n1', '', DateTime.utc(2026, 11, 1)),
          ('n2', '', DateTime.utc(2026, 11, 2)),
        ],
      );
      final sent = jsonEncode(parts.single.toPayload());
      expect(sent, isNot(contains('Therapy')));
      expect(sent, isNot(contains('Trip')));
    });

    test(
      'text past the most parts is left off, and the parts that remain are whole',
      () {
        final parts = chatMessageParts(_chatId, _message('q' * 300000));
        expect(parts, hasLength(chatMessagePartsMax));
        final text = chatMessageOf(parts)!.text;
        expect(text.length, lessThan(300000));
        expect(text.length, greaterThan(chatMessagePartsMax * 2000));
      },
    );

    test(
      'a message is whole only with every part, from 0, and agreeing on how many',
      () {
        final parts = chatMessageParts(_chatId, _message('w' * 9000));
        expect(chatMessageOf(parts.sublist(1)), isNull);
        expect(chatMessageOf(parts.sublist(0, parts.length - 1)), isNull);
        expect(chatMessageOf(const []), isNull);
      },
    );
  });

  group('reading a payload', () {
    Map<String, Object?> part0() => {
      'kind': 'chatMessage',
      'chatId': _chatId,
      'messageId': '0195f0d0-bbbb-4ccc-8ddd-eeeeeeeeeeee',
      'part': 0,
      'parts': 1,
      'text': 'hi',
      'role': 'user',
      'at': 1,
    };

    test('a good part reads, and a bad one does not', () {
      expect(ChatMessagePart.fromPayload(part0()), isNotNull);
      for (final bad in <Map<String, Object?>>[
        {...part0(), 'role': 'system'},
        {...part0()}..remove('role'),
        {...part0()}..remove('at'),
        {...part0(), 'part': 1},
        {...part0(), 'parts': 0},
        {...part0(), 'parts': chatMessagePartsMax + 1},
        {...part0(), 'text': 4},
        {...part0(), 'chatId': 7},
      ]) {
        expect(ChatMessagePart.fromPayload(bad), isNull, reason: '$bad');
      }
      expect(ChatMessagePart.fromPayload('nope'), isNull);
    });

    test(
      'a chat record keeps what a later build wrote, and merges field by field',
      () {
        final raw = {
          'kind': 'chat',
          'chatId': _chatId,
          'title': {'v': 'Trip', 'at': 5},
          'model': {
            'v': {'kind': 'cloud', 'id': 'cloud', 'label': 'Kapy AI Cloud'},
            'at': 5,
          },
          'createdAt': 1,
          'pinned': true,
        };
        final meta = ChatMeta.fromPayload(raw)!;
        expect(meta.toPayload()['pinned'], isTrue);
        final other = ChatMeta.fromPayload({
          ...raw,
          'title': {'v': 'Kochi', 'at': 9},
        })!;
        expect(meta.merge(other).title.v, 'Kochi');
        expect(other.merge(meta).title.v, 'Kochi');
        expect(
          chatSig(meta.merge(other).toPayload()),
          chatSig(other.merge(meta).toPayload()),
        );
        expect(
          ChatMeta.fromPayload({
            ...raw,
            'title': {'v': '', 'at': 1},
          }),
          isNull,
        );
        expect(ChatMeta.fromPayload({...raw, 'createdAt': 'x'}), isNull);
      },
    );

    test('a title past the most is cut', () {
      final meta = ChatMeta.fromPayload({
        'kind': 'chat',
        'chatId': _chatId,
        'title': {'v': 'x' * 500, 'at': 5},
        'model': {
          'v': {'kind': 'cloud', 'id': 'cloud', 'label': 'Kapy AI Cloud'},
          'at': 5,
        },
        'createdAt': 1,
      })!;
      expect(meta.title.v.length, chatTitleMax);
    });
  });

  group('a chat about a recording', () {
    const recording = KapyRecordingRef(noteId: 'n1', hash: 'h1');
    const wire = {'noteId': 'n1', 'hash': 'h1'};

    KapyChat chat({
      String title = 'Pricing',
      int titleAt = 5,
      KapyRecordingRef? link,
    }) => KapyChat(
      id: _chatId,
      title: title,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(titleAt),
      titleAt: DateTime.fromMillisecondsSinceEpoch(titleAt),
      modelAt: DateTime.fromMillisecondsSinceEpoch(1),
      model: KapyModel.cloud,
      recording: link,
    );

    test('carries its recording in the chat record', () {
      final payload = ChatMeta.of(chat(link: recording)).toPayload();
      expect(payload['recording'], wire);
      expect(
        ChatMeta.fromPayload(jsonDecode(jsonEncode(payload)))!.recording,
        recording,
      );
      expect(ChatMeta.of(chat()).toPayload().containsKey('recording'), isFalse);
    });

    test('keeps it through a rename on a build that does not know it', () {
      // A build from before it holds the record as pulled, with the link
      // among the fields it does not know, and its own chat without it.
      final pulled = ChatMeta.fromPayload(
        ChatMeta.of(chat(link: recording)).toPayload(),
      )!;
      final renamed = ChatMeta.of(
        chat(title: 'Invoice split', titleAt: 9),
      ).merge(pulled);
      expect(renamed.title.v, 'Invoice split');
      expect(renamed.toPayload()['recording'], wire);
    });

    test('an answer keeps how far into it it read', () {
      final message = KapyMessage(
        id: '0195f0d0-bbbb-4ccc-8ddd-eeeeeeeeeeee',
        role: KapyRole.assistant,
        text: 'Annual plan first.',
        at: DateTime.utc(2026, 11, 17, 10),
        model: KapyModel.cloud,
        readTo: const Duration(minutes: 12),
      );
      final back = chatMessageOf([
        for (final part in chatMessageParts(_chatId, message))
          ChatMessagePart.fromPayload(
            jsonDecode(jsonEncode(part.toPayload())),
          )!,
      ])!;
      expect(back.readTo, const Duration(minutes: 12));
      expect(
        chatMessageParts(_chatId, _message('x')).single.toPayload(),
        isNot(contains('readTo')),
      );
    });
  });

  group('a chat about a period', () {
    final week = RecapPeriod.containing(
      DateTime(2026, 11, 19),
      RecapKind.week,
      firstWeekday: DateTime.monday,
    );
    const wire = {'kind': 'week', 'first': '2026-11-16', 'last': '2026-11-22'};

    KapyChat chat({
      String title = 'What did I get done this week?',
      int titleAt = 5,
      RecapPeriod? scope,
      List<KapyMessage> messages = const [],
    }) => KapyChat(
      id: _chatId,
      title: title,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(titleAt),
      titleAt: DateTime.fromMillisecondsSinceEpoch(titleAt),
      modelAt: DateTime.fromMillisecondsSinceEpoch(1),
      model: KapyModel.cloud,
      scope: scope,
      messages: messages,
    );

    test('carries its period in the chat record', () {
      final payload = ChatMeta.of(chat(scope: week)).toPayload();
      expect(payload['scope'], wire);
      expect(
        ChatMeta.fromPayload(jsonDecode(jsonEncode(payload)))!.scope,
        week,
      );
      expect(ChatMeta.of(chat()).toPayload().containsKey('scope'), isFalse);
    });

    test('an older build keeps it, and reads the chat as an ordinary one', () {
      // A build from before it reads the record with the period among the
      // fields it does not know: the chat is whole without it, titled by its
      // question, and a rename there writes the period back.
      final payload =
          jsonDecode(jsonEncode(ChatMeta.of(chat(scope: week)).toPayload()))
              as Map;
      final pulled = ChatMeta.fromPayload(payload)!;
      expect(pulled.title.v, 'What did I get done this week?');
      expect(pulled.model.v, KapyModel.cloud.toJson());
      expect(pulled.extra.keys, ['scope']);
      final renamed = ChatMeta.of(
        chat(title: 'Week notes', titleAt: 9),
      ).merge(pulled);
      expect(renamed.title.v, 'Week notes');
      expect(renamed.toPayload()['scope'], wire);
      expect(renamed.scope, week);
    });

    test('a period that is not one leaves an ordinary chat', () {
      for (final raw in [
        {'kind': 'week', 'first': '2026-11-16', 'last': '2026-12-16'},
        'November',
        {'kind': 'year'},
      ]) {
        final payload = {...ChatMeta.of(chat()).toPayload(), 'scope': raw};
        final meta = ChatMeta.fromPayload(jsonDecode(jsonEncode(payload)))!;
        expect(meta.scope, isNull);
        expect(meta.toPayload()['scope'], raw, reason: 'kept as it came');
      }
    });

    test('the chat book keeps it on the device and from the account', () async {
      final store = MemoryStore();
      final book = KapyChatBook(store);
      await book.load();
      final asked = chat(
        scope: week,
        messages: [
          KapyMessage(
            id: 'q',
            role: KapyRole.user,
            text: 'What did I get done this week?',
            at: DateTime.fromMillisecondsSinceEpoch(5),
          ),
        ],
      );
      book.put(asked);
      final reopened = KapyChatBook(store);
      await reopened.load();
      expect(reopened.chats.single.scope, week);
      expect(
        chatFromJson(jsonDecode(jsonEncode(chatToJson(asked))))!.scope,
        week,
      );

      final elsewhere = KapyChatBook(MemoryStore());
      await elsewhere.load();
      elsewhere.applyRemoteChat(
        ChatMeta.fromPayload(
          jsonDecode(jsonEncode(ChatMeta.of(asked).toPayload())),
        )!,
        1,
      );
      expect(elsewhere.chats.single.scope, week);
    });
  });

  group('what an answer changed', () {
    KapyMessage changed(KapyAct act) => KapyMessage(
      id: '0195f0d0-bbbb-4ccc-8ddd-eeeeeeeeeeee',
      role: KapyRole.assistant,
      text: 'The four lines are tasks now.',
      at: DateTime.utc(2026, 11, 17, 10),
      model: KapyModel.cloud,
      act: act,
    );

    test('reads back as it was made', () {
      const act = KapyAct(
        status: KapyActStatus.applied,
        changed: 4,
        tasks: 4,
        noteId: 'kyoto',
        lines: [
          (added: false, text: 'Suica card'),
          (added: true, text: 'Buy a Suica card'),
        ],
        sources: ['https://www.japan.travel/en/'],
      );
      final parts = chatMessageParts(_chatId, changed(act));
      final back = chatMessageOf([
        for (final part in parts)
          ChatMessagePart.fromPayload(part.toPayload())!,
      ])!;
      expect(back.act, act);
      expect(back.text, 'The four lines are tasks now.');
    });

    test('a long change keeps its counts and fits its first part, the lines '
        'that do not fit left off', () {
      final act = KapyAct(
        status: KapyActStatus.suggested,
        removesMost: true,
        removed: 40,
        noteId: 'kyoto',
        lines: [
          for (var i = 0; i < 40; i++) (added: i.isEven, text: 'Line $i ' * 30),
        ],
        sources: [for (var i = 0; i < 10; i++) 'https://example.org/$i'],
      );
      final parts = chatMessageParts(_chatId, changed(act));
      expect(_bytes(parts.first), lessThanOrEqualTo(chatPayloadMax));
      final back = chatMessageOf(parts)!.act!;
      expect(back.status, KapyActStatus.suggested);
      expect(back.removesMost, isTrue);
      expect(back.removed, 40);
      expect(back.lines, isNotEmpty);
      expect(back.lines.length, lessThan(40));
      expect(back.lines.first, act.lines.first);
      expect(chatMessageOf(parts)!.text, 'The four lines are tasks now.');
    });

    test('a record a later build wrote, or a broken one, reads as a plain '
        'answer', () {
      final head = chatMessageParts(
        _chatId,
        changed(const KapyAct(status: KapyActStatus.applied)),
      ).single.toPayload();
      for (final bad in <Object?>[
        {'status': 'reverted'},
        'applied',
        {'added': 3},
      ]) {
        final part = ChatMessagePart.fromPayload({...head, 'act': bad})!;
        expect(chatMessageOf([part])!.act, isNull, reason: '$bad');
      }
      final odd = ChatMessagePart.fromPayload({
        ...head,
        'act': {
          'status': 'applied',
          'lines': ['?no sign', '+kept', 7],
          'sources': [3, 'https://example.org/'],
        },
      })!;
      final act = chatMessageOf([odd])!.act!;
      expect(act.lines, [(added: true, text: 'kept')]);
      expect(act.sources, ['https://example.org/']);
    });
  });

  test('a talk carries when it began in the chat record, and how long it '
      'went is read from its last answer', () {
    final began = DateTime.fromMillisecondsSinceEpoch(1000);
    final talk = KapyChat(
      id: _chatId,
      title: 'What did I promise Arjun?',
      createdAt: began,
      updatedAt: began,
      model: KapyModel.cloud,
      talk: began,
      messages: [
        KapyMessage(
          id: 'a',
          role: KapyRole.assistant,
          text: 'The pricing page.',
          at: began.add(const Duration(minutes: 2)),
        ),
      ],
    );
    final payload = jsonDecode(jsonEncode(ChatMeta.of(talk).toPayload()));
    final pulled = ChatMeta.fromPayload(payload)!;
    expect(pulled.talk, began);
    expect(talk.talked, const Duration(minutes: 2));
    final typed = KapyChat(
      id: _chatId,
      title: 'Typed',
      createdAt: began,
      updatedAt: began,
      model: KapyModel.cloud,
    );
    expect(ChatMeta.of(typed).toPayload().toString(), isNot(contains('talk')));
    expect(typed.talked, isNull);
  });
}
