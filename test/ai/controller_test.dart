import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/core/talk_in_build.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/device_model.dart';
import 'package:kapy_notes/ai/kapy_actions.dart' show KapyHost;
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_chat_book.dart';
import 'package:kapy_notes/ai/kapy_attachment.dart';
import 'package:kapy_notes/ai/local_tools.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/ai/recording_context.dart';
import 'package:kapy_notes/ai/recording_translation.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/ai/tool_helper.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/speech/live_translation.dart';
import 'package:kapy_notes/speech/moments.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_api.dart'
    show protocolHeader, protocolVersion;
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import '../audio/live_translation_test.dart' show FakeLiveEngine;
import '../billing/billing_fakes.dart';
import 'ai_fakes.dart';
import 'fake_cli.dart';

final _resetsAt = testNow.add(const Duration(days: 14));
final _usage = {
  'used': 3,
  'limit': 500,
  'remaining': 497,
  'resetsAt': _resetsAt.toUtc().toIso8601String(),
};

const _link = KapyRecordingRef(noteId: 'standup', hash: 'pricing-call');

/// A recording of [minutes], a paragraph every ten seconds, Sanjay and Arjun
/// in turn.
NoteVoiceRef _voice({int minutes = 1, bool transcribed = true}) => NoteVoiceRef(
  offset: 8,
  hash: _link.hash,
  key: Uint8List(32),
  bytes: 2048,
  durationMs: minutes * 60000,
  transcript: transcribed
      ? VoiceTranscript(
          lang: 'en',
          engine: 'test',
          at: 0,
          segments: [
            for (var i = 0; i < minutes * 6; i++)
              TranscriptSegment(
                s: i * 10000,
                e: i * 10000 + 2000,
                t: i == 1
                    ? 'Can we split the first invoice across two months?'
                    : 'Line $i is about the pricing page, the annual plan '
                          'for next quarter, and what finance said about '
                          'the first invoice.',
                speaker: i % 2,
              ),
          ],
          speakers: const {0: 'Sanjay', 1: 'Arjun'},
        )
      : null,
  summary: VoiceSummary(
    engine: 'test',
    at: 0,
    title: 'Pricing call',
    points: ['Annual plan first'],
  ),
);

/// [text] as the fake translator gives it back: "ES" before the words of
/// each line, after its time mark.
String _inSpanish(String text) => [
  for (final line in text.split('\n'))
    switch (timeMarkPattern.matchAsPrefix(line)) {
      null when line.startsWith('- ') => '- ES ${line.substring(2)}',
      null => 'ES $line',
      final mark =>
        '${line.substring(0, mark.end)} ES${line.substring(mark.end)}',
    },
].join('\n');

void main() {
  late MemoryStore store;
  late FakeDeviceModel device;
  late FakeLocalTool codex;
  late FakeLocalTool claude;
  late InMemorySecureStore secrets;
  late List<http.Request> sent;
  late http.Response Function(http.Request) server;

  setUp(() {
    store = MemoryStore();
    device = FakeDeviceModel();
    codex = FakeLocalTool(KapyAccountKind.codex);
    claude = FakeLocalTool(KapyAccountKind.claudeCode);
    secrets = InMemorySecureStore();
    sent = [];
    server = (request) => request.url.path.endsWith('/ai/usage')
        ? http.Response(jsonEncode(_usage), 200)
        : http.Response(
            jsonEncode({'answer': 'cloud answer', 'usage': _usage}),
            200,
          );
  });

  Future<KapyAiController> build({
    Billing? billing,
    List<Map<String, Object?>>? notes,
    NotesStore? noteStore,
    LocalStore? local,
    KapyChatBook? chats,
    Map<String, String> environment = const {},
    ToolHelper? toolHelper,
    bool realTools = false,
    String? Function()? token,
    LiveTranslationEngine? translator,
    NoteMediaReader? media,
    KapyAttachmentStore? attachments,
    DateTime Function()? now,
    CalcEngine? calculator,
  }) async {
    final controller = KapyAiController(
      store: local ?? store,
      chats: chats,
      notes:
          noteStore ??
          await notesWith(
            notes ?? [noteJson('lisbon', 'Lisbon trip\nflights')],
            store: local ?? store,
          ),
      device: device,
      translator: translator,
      billing: billing,
      token: token ?? () => 'session-token',
      client: MockClient((request) async {
        sent.add(request);
        return server(request);
      }),
      secrets: secrets,
      codex: realTools ? null : codex,
      claudeCode: realTools ? null : claude,
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: now ?? () => testNow,
      environment: environment,
      toolHelper: toolHelper ?? FakeToolHelper(answers: false),
      media: media,
      attachments: attachments,
      calculator: calculator == null ? null : () => calculator,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  group('whether this account may talk', () {
    test('a build without talking never asks, and never shows Talk', () async {
      talkInBuild = false;
      addTearDown(() => talkInBuild = true);
      server = (request) => request.url.path.endsWith('/voice/usage')
          ? http.Response('{"usedSeconds":0}', 200)
          : http.Response('{}', 200);
      store.data['kapyAi.v1'] = {
        'talkOffered': true,
        'talkAskedAt': testNow.millisecondsSinceEpoch,
      };
      final ai = await build(billing: await billingOn(pro: true));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isFalse);
      expect(sent.where((r) => r.url.path.endsWith('/voice/usage')), isEmpty);
    });

    test('Talk shows once the server answers for the account, and hides '
        'on its 404', () async {
      var answer = http.Response('{"error":"voice-off"}', 404);
      server = (request) => request.url.path.endsWith('/voice/usage')
          ? answer
          : http.Response('{}', 200);
      var now = testNow;
      final ai = await build(
        billing: await billingOn(pro: true),
        now: () => now,
      );
      expect(ai.talkOffered, isFalse);
      ai.checkTalk();
      await settle();
      final asked = sent.where((r) => r.url.path.endsWith('/voice/usage'));
      expect(asked, hasLength(1));
      expect(asked.single.headers['authorization'], 'Bearer session-token');
      expect(ai.talkOffered, isFalse);

      // Switched on: not asked again within a few hours, then asked again.
      answer = http.Response('{"usedSeconds":0}', 200);
      now = now.add(const Duration(hours: 2));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isFalse);
      now = now.add(const Duration(hours: 2));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isTrue);

      // Offline, or the server failing, leaves it as it was.
      answer = http.Response('{}', 502);
      now = now.add(const Duration(hours: 4));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isTrue);
      server = (request) => throw const SocketException('offline');
      now = now.add(const Duration(hours: 4));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isTrue);
    });

    test('a server error while talking is off leaves it off; a change is '
        'told; a sign-out forgets it, and a sign-in asks at once', () async {
      var answer = http.Response('{"error":"voice-off"}', 404);
      var offline = false;
      server = (request) {
        if (!request.url.path.endsWith('/voice/usage')) {
          return http.Response('{}', 200);
        }
        if (offline) throw const SocketException('offline');
        return answer;
      };
      var now = testNow;
      final session = FakeSession()..signIn('user-1');
      final ai = await build(
        billing: billingFor(session, FakeBillingApi()),
        token: () => session.userId == null ? null : 'session-token',
        now: () => now,
      );
      Iterable<http.BaseRequest> asked() =>
          sent.where((r) => r.url.path.endsWith('/voice/usage'));
      await settle();
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isFalse);
      expect(asked().last.headers[protocolHeader], '$protocolVersion');

      answer = http.Response('{}', 502);
      now = now.add(const Duration(hours: 4));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isFalse, reason: 'a 5xx says nothing');

      var told = 0;
      ai.addListener(() => told++);
      answer = http.Response('{"usedSeconds":0}', 200);
      now = now.add(const Duration(hours: 4));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isTrue);
      expect(told, greaterThan(0));

      offline = true;
      session.signOut();
      await settle();
      expect(ai.talkOffered, isFalse);
      session.signIn('user-2');
      await settle();
      expect(
        ai.talkOffered,
        isFalse,
        reason: "the last account's answer is not this one's",
      );
      offline = false;
      ai.checkTalk();
      await settle();
      expect(
        ai.talkOffered,
        isTrue,
        reason: 'a sign-in whose ask failed is asked again, not hours later',
      );

      session.signOut();
      await settle();
      final before = asked().length;
      session.signIn('user-3');
      await settle();
      expect(asked().length, before + 1, reason: 'a sign-in asks at once');
      expect(ai.talkOffered, isTrue);
    });

    test('Pro needed or a sign-in needed still means talking is on', () async {
      server = (request) => request.url.path.endsWith('/voice/usage')
          ? http.Response('{"error":"pro-required"}', 402)
          : http.Response('{}', 200);
      final ai = await build(billing: await billingOn(pro: false));
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isTrue);
    });

    test('signed out there is no Talk, and none is asked about', () async {
      server = (request) => http.Response('{"usedSeconds":0}', 200);
      store.data['kapyAi.v1'] = {
        'talkOffered': true,
        'talkAskedAt': testNow.millisecondsSinceEpoch,
      };
      final ai = await build(token: () => null);
      ai.checkTalk();
      await settle();
      expect(ai.talkOffered, isFalse);
      expect(sent.where((r) => r.url.path.endsWith('/voice/usage')), isEmpty);
    });
  });

  group('a rich answer', () {
    test("the person's own account gets the rules, refs and marks, the "
        'answer keeps what its handles stand for, and the chat so far goes '
        "back with this question's handles and never a note's id; this "
        "device's model gets none of it", () async {
      final temp = await Directory.systemTemp.createTemp('kapy-rich-');
      addTearDown(() => temp.delete(recursive: true));
      final trip = Note(
        id: 'note-7f3a',
        body: 'Lisbon trip\n${NoteAttachmentRef.placeholder}\nflights booked',
        attachments: [
          NoteFileRef(
            offset: 12,
            hash: 'bb22',
            key: Uint8List(32),
            mime: 'application/pdf',
            bytes: 1,
            name: 'tickets.pdf',
          ),
        ],
        createdAt: testNow,
        updatedAt: testNow,
      );
      final ai = await build(
        billing: await billingOn(pro: false),
        notes: [trip.toJson()],
        media: NoteMediaReader(
          blobs: BlobStore(directory: Directory('${temp.path}/blobs')),
          native: const _NoNative(),
          cache: () async => Directory('${temp.path}/cache'),
        ),
      );
      ai.accounts;
      await settle();
      ai.pickModel(
        ai.accounts
            .firstWhere((account) => account.kind == KapyAccountKind.codex)
            .models
            .single,
      );
      codex.reply =
          'Your tickets:\n\n![the tickets](kapy:m1)\n\n'
          'From [Lisbon trip](kapy:n1), not [Rome](kapy:n9) (m1).';
      await ai.ask('Show me the Lisbon tickets');
      await ai.proceed();
      final first = codex.asked.single;
      expect(first.handles, isNotNull);
      expect(instructionsFor(first), contains(richRules));
      expect(first.notes.single.text, contains('[File m1 "tickets.pdf"]'));
      expect(answerPrompt(first), contains('<note ref="n1" '));
      expect(
        ai.current!.messages.last.text,
        'Your tickets:\n\n![the tickets](kapy:media/note-7f3a/bb22)\n\n'
        'From [Lisbon trip](kapy:note/note-7f3a), not Rome.',
      );

      codex.reply = 'Booked.';
      await ai.ask('Is the Lisbon flight booked?');
      if (ai.pending is KapyAccountConsent) await ai.proceed();
      final again = codex.asked.last;
      expect(
        again.history[1].text,
        'Your tickets:\n\n![the tickets](kapy:m1)\n\n'
        'From [Lisbon trip](kapy:n1), not Rome.',
      );
      expect(answerPrompt(again), isNot(contains('note-7f3a')));
      expect(answerPrompt(again), isNot(contains('bb22')));

      ai.pickModel(FakeDeviceModel.apple);
      await ai.ask('Which Lisbon flight?');
      final mine = device.asked.last;
      expect(mine.handles, isNull);
      expect(instructionsFor(mine), isNot(contains(richRules)));
      expect(answerPrompt(mine), isNot(contains('ref=')));
      expect(mine.notes.single.text, isNot(contains('[File m')));
      expect(
        mine.history[1].text,
        'Your tickets:\n\n[file: the tickets]\n\n'
        'From Lisbon trip, not Rome.',
      );
      expect(answerPrompt(mine), isNot(contains('note-7f3a')));
    });
  });

  group("what a rich answer shows, checked as it's drawn", () {
    late Directory temp;
    late BlobStore blobs;
    late _HiddenHost host;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('kapy-shown-');
      blobs = BlobStore(directory: Directory('${temp.path}/blobs'));
      host = _HiddenHost();
    });

    tearDown(() => temp.delete(recursive: true));

    Note withPicture(
      String id,
      String title,
      String hash, {
      bool hidden = false,
      bool trashed = false,
    }) => Note(
      id: id,
      body: '$title\n${NoteAttachmentRef.placeholder}',
      attachments: [
        NoteImageRef(
          offset: title.length + 1,
          hash: hash,
          key: Uint8List(32),
          mime: 'image/png',
          width: 40,
          height: 20,
          bytes: 1,
        ),
      ],
      createdAt: testNow,
      updatedAt: testNow,
      hiddenAt: hidden ? testNow : null,
      trashedAt: trashed ? testNow : null,
    );

    Future<KapyAiController> shown(String hash) async {
      store.data['notes.v1'] = [
        withPicture('trip', 'Lisbon trip', hash).toJson(),
        withPicture('gone', 'Old receipts', 'ffff00').toJson(),
        withPicture('secret', 'Diary', hash, hidden: true).toJson(),
        withPicture('bin', 'Old trip', hash, trashed: true).toJson(),
      ];
      final notes = NotesStore(store, now: () => testNow, blobs: blobs);
      await notes.load();
      final ai = await build(noteStore: notes);
      ai.host = host;
      return ai;
    }

    test(
      "a link to a note shows that note's title now, and none for a "
      'note unknown, deleted, or hidden while Hidden Notes is locked',
      () async {
        final ai = await shown('aa11');
        expect(ai.linkedNote('trip'), 'Lisbon trip');
        expect(ai.linkedNote('bin'), isNull);
        expect(ai.linkedNote('secret'), isNull);
        expect(ai.linkedNote('nowhere'), isNull);
        host.hiddenOpen = true;
        expect(ai.linkedNote('secret'), 'Diary');
      },
    );

    testWidgets('a picture shows while it may be read and its bytes are '
        'here, and otherwise its words', (tester) async {
      await tester.runAsync(() async {
        final hash = await blobs.put(
          img.encodePng(img.Image(width: 40, height: 20)),
          extension: 'png',
        );
        final ai = await shown(hash);
        expect(await ai.answerPicture('media/trip/$hash'), isNotNull);
        expect(await ai.answerPicture('media/gone/ffff00'), isNull);
        expect(ai.answerPicture('media/secret/$hash'), isNull);
        expect(ai.answerPicture('media/bin/$hash'), isNull);
        expect(ai.answerPicture('media/trip/ffff00'), isNull);
        expect(ai.answerPicture('drawing/trip'), isNull);
        expect(ai.answerPicture('file/$hash'), isNull);
        expect(ai.answerPicture('note/trip'), isNull);
        expect(ai.answerPicture('m1'), isNull);
        host.hiddenOpen = true;
        expect(await ai.answerPicture('media/secret/$hash'), isNotNull);
      });
    });

    test("a video, a recording and a file show from their note while it "
        "may be read and still holds them; anything else is its words", () async {
      final key = Uint8List(32);
      Note holding(String id, String title, {bool hidden = false}) {
        const p = NoteAttachmentRef.placeholder;
        return Note(
          id: id,
          body: '$title\n$p\n$p\n$p',
          attachments: [
            NoteVideoRef(
              offset: title.length + 1,
              hash: 'v1',
              key: key,
              mime: 'video/mp4',
              bytes: 1,
              width: 16,
              height: 9,
              durationMs: 38000,
            ),
            NoteVoiceRef(
              offset: title.length + 3,
              hash: 'r1',
              key: key,
              bytes: 1,
              durationMs: 60000,
            ),
            NoteFileRef(
              offset: title.length + 5,
              hash: 'f1',
              key: key,
              mime: 'application/pdf',
              bytes: 1,
              name: 'hotel-booking.pdf',
            ),
          ],
          createdAt: testNow,
          updatedAt: testNow,
          hiddenAt: hidden ? testNow : null,
        );
      }

      store.data['notes.v1'] = [
        holding('trip', 'Lisbon trip').toJson(),
        holding('secret', 'Diary', hidden: true).toJson(),
      ];
      const attached = KapyAttachment(
        kind: KapyAttachmentKind.file,
        hash:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        name: 'lease.pdf',
        mime: 'application/pdf',
        bytes: 1,
      );
      const photo = KapyAttachment(
        kind: KapyAttachmentKind.picture,
        hash:
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        name: 'receipt.jpg',
        mime: 'image/jpeg',
        bytes: 1,
      );
      store.data['kapyAi.chats.v1'] = {
        'chats': [
          {
            'id': 'c',
            'title': 't',
            'createdAt': 0,
            'updatedAt': 0,
            'model': KapyModel.cloud.toJson(),
            'messages': [
              {
                'id': 'q',
                'role': 'user',
                'text': 'what does it say?',
                'at': 0,
                'attached': [attached.toJson(), photo.toJson()],
              },
            ],
          },
        ],
      };
      final notes = NotesStore(store, now: () => testNow, blobs: blobs);
      await notes.load();
      final ai = await build(noteStore: notes);
      ai.host = host;

      AnswerNoteMedia? inNote(String handle) =>
          ai.answerMedia(handle) as AnswerNoteMedia?;
      expect(inNote('media/trip/v1')?.ref, isA<NoteVideoRef>());
      expect(inNote('media/trip/v1')?.noteTitle, 'Lisbon trip');
      expect(inNote('media/trip/r1')?.ref, isA<NoteVoiceRef>());
      expect(inNote('media/trip/f1')?.ref, isA<NoteFileRef>());
      expect(ai.answerMedia('media/trip/gone'), isNull);
      expect(ai.answerMedia('media/secret/v1'), isNull);
      expect(ai.answerMedia('media/nowhere/v1'), isNull);
      expect(ai.answerMedia('drawing/trip'), isNull);
      expect(ai.answerMedia('note/trip'), isNull);
      expect(ai.answerMedia('m2'), isNull);
      expect(
        (ai.answerMedia(
                  'file/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
                )
                as AnswerAttachedMedia?)
            ?.file
            .name,
        'lease.pdf',
      );
      expect(
        ai.answerMedia(
          'file/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        ),
        isNull,
      );
      expect(
        ai.answerMedia(
          'file/cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
        ),
        isNull,
      );
      host.hiddenOpen = true;
      expect(inNote('media/secret/v1')?.noteTitle, 'Diary');
    });

    test("a sum is worked out with the notes' own calculator, and left as "
        'it was written without one', () async {
      final calc = answerBlocks(
        ':::calc\nFlights: 412\nHotel: 588\nTotal\n:::',
      ).whereType<AnswerCalc>().single;
      final without = await build();
      expect(without.answerCalc(calc), isNull);
      final ai = await build(calculator: CalcEngine());
      expect(ai.answerCalc(calc)?.total?.text, '1,000');
    });
  });

  group('plans', () {
    test('Pro starts on Kapy AI Cloud and shows its usage', () async {
      final ai = await build(billing: await billingOn(pro: true));
      expect(ai.isPro, isTrue);
      expect(ai.defaultModel, KapyModel.cloud);
      expect(ai.cloudUsage, isNull);
      await settle();
      expect(ai.cloudUsage?.remaining, 497);
    });

    test('Free keeps a stored Cloud pick and cannot use it', () async {
      final ai = await build(billing: await billingOn(pro: false));
      expect(ai.isPro, isFalse);
      expect(ai.defaultModel, FakeDeviceModel.apple);
      ai.defaultModel = KapyModel.cloud;
      // Kept rather than swapped for something they did not pick, and held
      // with the device offered as the way forward.
      expect(ai.defaultModel, KapyModel.cloud);
      expect(ai.cloudUsage, isNull);
      await ai.ask('Lisbon?');
      final locked = ai.pending! as KapyCloudLocked;
      expect(locked.upgrade, isTrue);
      expect(locked.signIn, isFalse);
      expect(locked.fallbacks, [FakeDeviceModel.apple]);
      expect(sent.where((r) => r.url.path.contains('/ai/')), isEmpty);
    });

    test('signed out, Cloud asks them to sign in and upgrade', () async {
      final ai = await build(
        billing: billingFor(FakeSession(), FakeBillingApi()),
        token: () => null,
      );
      ai.defaultModel = KapyModel.cloud;
      await ai.ask('Lisbon?');
      final locked = ai.pending! as KapyCloudLocked;
      expect(locked.signIn, isTrue);
      expect(locked.upgrade, isTrue);
      expect(sent, isEmpty);
    });

    test('signing in to Pro from the card moves the question on', () async {
      final session = FakeSession();
      final api = FakeBillingApi()..answer = () => entitlementsFor(pro: true);
      final ai = await build(
        billing: billingFor(session, api),
        token: () => session.userId == null ? null : 'session-token',
      );
      ai.defaultModel = KapyModel.cloud;
      await ai.ask('Lisbon?');
      expect(ai.pending, isA<KapyCloudLocked>());
      session.signIn('user-1');
      await settle();
      // Next is Cloud's own first-use notice, and nothing has been sent.
      expect(ai.pending, isA<KapyCloudConsent>());
      expect(sent.where((r) => r.method == 'POST'), isEmpty);
    });

    test('signed in without Pro, the card asks only for Pro', () async {
      final session = FakeSession();
      final api = FakeBillingApi()..answer = () => entitlementsFor(pro: false);
      final ai = await build(
        billing: billingFor(session, api),
        token: () => session.userId == null ? null : 'session-token',
      );
      ai.defaultModel = KapyModel.cloud;
      await ai.ask('Lisbon?');
      expect((ai.pending! as KapyCloudLocked).signIn, isTrue);
      session.signIn('user-1');
      await settle();
      final locked = ai.pending! as KapyCloudLocked;
      expect(locked.signIn, isFalse);
      expect(locked.upgrade, isTrue);
    });

    Future<KapyPending?> cloudSays(int status, [String body = '{}']) async {
      server = (request) => request.url.path.endsWith('/ai/usage')
          ? http.Response(jsonEncode(_usage), 200)
          : http.Response(body, status);
      final ai = await build(billing: await billingOn(pro: true));
      await ai.ask('Lisbon?');
      await ai.proceed();
      return ai.pending;
    }

    test('the server saying no Pro asks for an upgrade', () async {
      final locked = await cloudSays(402) as KapyCloudLocked;
      expect(locked.upgrade, isTrue);
      expect(locked.signIn, isFalse);
    });

    test('the server ending the session asks them to sign in', () async {
      final locked =
          await cloudSays(401, '{"error":"unauthorized"}') as KapyCloudLocked;
      expect(locked.signIn, isTrue);
      expect(locked.upgrade, isFalse);
    });

    test("a 401 that isn't the server's, from a Wi-Fi sign-in page, is "
        'tried again', () async {
      final failed =
          await cloudSays(401, '<html>Sign in to the Wi-Fi</html>')
              as KapyFailed;
      expect(failed.retry, isTrue);
    });

    test('only what a retry can fix is tried again', () async {
      final update = await cloudSays(426) as KapyFailed;
      expect(update.message, 'Update Kapy Notes to use Kapy AI Cloud.');
      expect(update.retry, isFalse);
      expect((await cloudSays(502) as KapyFailed).retry, isTrue);
    });

    test('a Free chat on Cloud is held, not swapped', () async {
      store.data['kapyAi.chats.v1'] = {
        'chats': [
          {
            'id': 'c',
            'title': 't',
            'createdAt': 0,
            'updatedAt': 0,
            'model': KapyModel.cloud.toJson(),
            'messages': [],
          },
        ],
      };
      final ai = await build(billing: await billingOn(pro: false));
      ai.openChat('c');
      expect(ai.model, KapyModel.cloud);
      await ai.ask('Lisbon?');
      expect((ai.pending! as KapyCloudLocked).fallbacks, [
        FakeDeviceModel.apple,
      ]);
    });

    test('own accounts and the device answer on Free', () async {
      final ai = await build(billing: await billingOn(pro: false));
      ai.accounts;
      await settle();
      final codexModel = ai.accounts
          .firstWhere((account) => account.kind == KapyAccountKind.codex)
          .models
          .single;
      ai.pickModel(codexModel);
      await ai.ask('Lisbon?');
      expect(ai.pending, isA<KapyAccountConsent>());
      await ai.proceed();
      expect(ai.current!.messages.last.text, 'tool answer');
      expect(codex.asked.single.notes.single.id, 'lisbon');
    });

    test('a stored default that is no longer pickable falls back', () async {
      final ai = await build(billing: await billingOn(pro: true));
      ai.defaultModel = FakeDeviceModel.gemma;
      // Gemma is gone but this device can still answer, and it was a device
      // model that was picked: the cloud is not what that person chose.
      expect(ai.defaultModel, FakeDeviceModel.apple);
    });

    test('Pro that picked the device still answers on it', () async {
      final ai = await build(billing: await billingOn(pro: true));
      ai.defaultModel = FakeDeviceModel.apple;
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeDeviceModel.gemma,
        ),
      );
      expect(ai.defaultModel, FakeDeviceModel.gemma);
      await ai.ask('Lisbon?');
      // Pro's usage is read at start, the answer never leaves the device.
      expect(sent.where((r) => r.url.path != '/ai/usage'), isEmpty);
      expect(ai.current!.messages.last.text, 'device answer');
    });

    test('a device that cannot answer is offered, never switched to', () async {
      final ai = await build(billing: await billingOn(pro: true));
      ai.defaultModel = FakeDeviceModel.gemma;
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.needsSystemFeature,
          note: PlatformDeviceModel.appleOffNoRoom,
        ),
      );
      // Their choice stands: nothing leaves the device until they tap.
      expect(ai.defaultModel, FakeDeviceModel.gemma);
      await ai.ask('Lisbon?');
      final failed = ai.pending! as KapyFailed;
      expect(failed.message, PlatformDeviceModel.appleOffNoRoom);
      expect(failed.fallbacks, [KapyModel.cloud]);
      expect(sent, isEmpty);
      // Tapping the cloud asks its consent, and only then sends.
      await ai.answerWith(KapyModel.cloud);
      expect(ai.pending, isA<KapyCloudConsent>());
      expect(sent, isEmpty);
      await ai.proceed();
      expect(ai.current!.messages.last.text, 'cloud answer');
    });

    test('Free is offered no cloud on a device that cannot answer', () async {
      final ai = await build(billing: await billingOn(pro: false));
      ai.defaultModel = FakeDeviceModel.gemma;
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.needsSystemFeature,
          note: PlatformDeviceModel.appleOffNoRoom,
        ),
      );
      await ai.ask('Lisbon?');
      final failed = ai.pending! as KapyFailed;
      expect(failed.fallbacks, isEmpty);
      expect(sent, isEmpty);
    });

    test('a device that cannot answer offers the accounts too', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final ai = await build(
        billing: await billingOn(pro: true),
        environment: const {
          'APP_SANDBOX_CONTAINER_ID': 'com.kapybara.kapynotes',
        },
        toolHelper: FakeToolHelper(),
        realTools: true,
      );
      ai.accounts;
      await settle();
      final codex = ai.accounts.firstWhere(
        (a) => a.kind == KapyAccountKind.codex,
      );
      ai.defaultModel = FakeDeviceModel.gemma;
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.needsSystemFeature,
          note: PlatformDeviceModel.appleOffNoRoom,
        ),
      );
      await ai.ask('Lisbon?');
      final failed = ai.pending! as KapyFailed;
      // The cloud and the account are both offered, and neither has been used.
      expect(failed.fallbacks, contains(KapyModel.cloud));
      expect(failed.fallbacks, contains(codex.models.first));
      expect(sent.where((r) => r.method == 'POST'), isEmpty);
    });
  });

  group('what a question picks with @', () {
    Future<({KapyAiController ai, Map<String, Object?> body})> ask(
      List<KapyMention> mentions, {
      String? onScreen = 'trip',
    }) async {
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
      final ai = await build(
        billing: await billingOn(pro: true),
        notes: [
          noteJson('trip', 'Trip budget\nFlights 420'),
          noteJson('est', 'Estimates\n${'kitchen ' * 3000}'),
          noteJson('menu', 'Dinner menu\nPasta'),
          noteJson('lisbon', 'Lisbon trip\nflights'),
          for (var i = 0; i < 13; i++) noteJson('n$i', 'Note $i'),
        ],
      );
      await ai.ask('Compare these', onScreen: onScreen, mentions: mentions);
      final call = sent.lastWhere((r) => r.url.path.endsWith('/ai/answer'));
      return (ai: ai, body: jsonDecode(call.body) as Map<String, Object?>);
    }

    List<Object?> titles(Map<String, Object?> body) => [
      for (final note in body['notes']! as List)
        (note as Map<String, Object?>)['title'],
    ];

    test('reads the open note it points at and each pick, says what it read '
        'only in part, and the question keeps its picks alone', () async {
      const est = KapyMention(
        kind: KapyMentionKind.note,
        id: 'est',
        label: 'Estimates',
      );
      final (:ai, :body) = await ask([est]);
      expect(titles(body), ['Trip budget', 'Estimates']);
      expect(body['leftOut'], ['Read the first part of “Estimates”.']);
      final [question, answer] = ai.current!.messages;
      expect(question.mentions, [est]);
      expect(answer.leftOut, ['Read the first part of “Estimates”.']);
    });

    test('asked again on this device, the question keeps its picks', () async {
      const est = KapyMention(
        kind: KapyMentionKind.note,
        id: 'est',
        label: 'Estimates',
      );
      final (:ai, body: _) = await ask([est]);
      await ai.answerWith(FakeDeviceModel.apple);
      final question = ai.current!.messages.lastWhere(
        (message) => message.role == KapyRole.user,
      );
      expect(question.mentions.map((mention) => mention.id), ['est']);
      expect(ai.current!.messages.last.text, 'device answer');
      expect(
        ai.current!.messages.last.read.map((note) => note.noteId),
        containsAll(['trip', 'est']),
      );
    });

    test('Try again reads the same picks again', () async {
      const est = KapyMention(
        kind: KapyMentionKind.note,
        id: 'est',
        label: 'Estimates',
      );
      final (:ai, body: _) = await ask([est]);
      await ai.tryAgain();
      final call = sent.lastWhere((r) => r.url.path.endsWith('/ai/answer'));
      final again = jsonDecode(call.body) as Map<String, Object?>;
      expect(titles(again), ['Trip budget', 'Estimates']);
      expect(again['leftOut'], ['Read the first part of “Estimates”.']);
      final messages = ai.current!.messages;
      expect(
        [for (final message in messages) message.role],
        [KapyRole.user, KapyRole.assistant, KapyRole.assistant],
      );
      expect(messages.first.mentions.map((mention) => mention.id), ['est']);
      expect(messages.last.leftOut, ['Read the first part of “Estimates”.']);
    });

    test('a day or a folder reads the notes it held when picked', () async {
      final (ai: _, :body) = await ask([
        const KapyMention(
          kind: KapyMentionKind.day,
          id: '2026-11-17',
          label: 'Today',
          noteIds: ['menu', 'lisbon'],
        ),
      ], onScreen: null);
      expect(titles(body), ['Dinner menu', 'Lisbon trip']);
      expect(body['leftOut'], isNull);
    });

    test('more than one answer reads: the answer says how many it left '
        'out', () async {
      final (ai: _, :body) = await ask([
        KapyMention(
          kind: KapyMentionKind.folder,
          id: 'f1',
          label: 'Work',
          noteIds: [for (var i = 0; i < 13; i++) 'n$i'],
        ),
      ]);
      expect(titles(body), [
        'Trip budget',
        for (var i = 0; i < 11; i++) 'Note $i',
      ]);
      expect(body['leftOut'], [
        'Left out 2 notes you picked. Kapy AI reads up to 12 at once.',
      ]);
    });

    test('a folder past the most one pick brings counts every note it left '
        'out', () async {
      final (ai: _, :body) = await ask([
        KapyMention(
          kind: KapyMentionKind.folder,
          id: 'f1',
          label: 'Work',
          noteIds: [for (var i = 0; i < 13; i++) 'n$i'],
          beyond: 15,
        ),
      ]);
      expect(body['leftOut'], [
        'Left out 17 notes you picked. Kapy AI reads up to 12 at once.',
      ]);
    });
  });

  group('when no note holds the question’s words', () {
    late KapyAiController asked;
    Future<Map<String, Object?>> ask(
      String question, {
      String? onScreen,
      bool justOne = false,
    }) async {
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
      final ai = asked = await build(
        billing: await billingOn(pro: true),
        notes: [
          noteJson('standup', 'Standup\nShip the beta'),
          if (!justOne) noteJson('groceries', 'Groceries\nMilk'),
        ],
      );
      await ai.ask(question, onScreen: onScreen);
      final call = sent.lastWhere((r) => r.url.path.endsWith('/ai/answer'));
      final body = jsonDecode(call.body) as Map<String, Object?>;
      expect(ai.current!.messages.last.leftOut, body['leftOut'] ?? isEmpty);
      return body;
    }

    test(
      'it reads the latest notes instead, and says what it looked for',
      () async {
        final body = await ask(
          'What did the Dentist say?',
          onScreen: 'standup',
        );
        expect(
          [
            for (final note in body['notes']! as List)
              (note as Map<String, Object?>)['title'],
          ],
          ['Standup', 'Groceries'],
        );
        expect(body['leftOut'], [
          'No note mentions “Dentist”, so Kapy AI read your latest notes. Type '
              '@ to pick others.',
        ]);
        expect(asked.current!.messages.last.latest, 2);
        expect(asked.current!.messages.last.matching, 0);
      },
    );

    test('with one latest note, it says so', () async {
      final body = await ask('What did the Dentist say?', justOne: true);
      expect(body['leftOut'], [
        'No note mentions “Dentist”, so Kapy AI read your latest note. Type '
            '@ to pick others.',
      ]);
      expect(asked.current!.messages.last.latest, 1);
    });

    test(
      'Codex and Claude Code still read only the notes that match',
      () async {
        final ai = await build(
          billing: await billingOn(pro: false),
          notes: [
            noteJson('standup', 'Standup\nShip the beta'),
            noteJson('groceries', 'Groceries\nMilk'),
          ],
        );
        ai.accounts;
        await settle();
        ai.pickModel(
          ai.accounts
              .firstWhere((account) => account.kind == KapyAccountKind.codex)
              .models
              .single,
        );
        await ai.ask('What did the Dentist say?');
        await ai.proceed();
        expect(codex.asked.single.notes, isEmpty);
        expect(ai.current!.messages.last.latest, 0);
      },
    );

    test('the note on screen ranks first when it matches', () async {
      final body = await ask('What about the beta?', onScreen: 'standup');
      expect(
        [
          for (final note in body['notes']! as List)
            (note as Map<String, Object?>)['title'],
        ],
        ['Standup'],
      );
      expect(body['leftOut'], isNull);
    });

    test('a question of a place and a topic names its own words', () async {
      final body = await ask('How much is the Lisbon trip so far?');
      expect(body['notes'], hasLength(2));
      expect(body['leftOut'], [
        'No note mentions “Lisbon” or “trip”, so Kapy AI read your latest '
            'notes. Type @ to pick others.',
      ]);
    });
  });

  group('what a note holds beyond its words', () {
    final picture = Uint8List.fromList([0xff, 0xd8, 0xff, 9]);

    Future<({KapyAiController ai, Map<String, Object?> body, _Media media})>
    ask(Object? credits) async {
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
      server = (request) => request.url.path.endsWith('/ai/usage')
          ? http.Response(jsonEncode(_usage), 200)
          : http.Response(
              jsonEncode({
                'answer': 'Friday.',
                'usage': _usage,
                'credits': ?credits,
              }),
              200,
            );
      final media = _Media(picture);
      final ai = await build(billing: await billingOn(pro: true), media: media);
      await ai.ask('What does the photo of Lisbon say?');
      final call = sent.lastWhere((r) => r.url.path.endsWith('/ai/answer'));
      return (
        ai: ai,
        body: jsonDecode(call.body) as Map<String, Object?>,
        media: media,
      );
    }

    test('Kapy AI Cloud is sent the pictures, and the answer keeps what it '
        'looked at and what it cost', () async {
      final (:ai, :body, :media) = await ask(2);
      expect(media.pictures, [true]);
      expect(body['images'], [
        {'note': 0, 'kind': 'picture', 'data': base64.encode(picture)},
      ]);
      expect(body['leftOut'], [
        'Left out 1 video. Kapy AI looks at up to 2 in one answer.',
      ]);
      expect(
        (body['notes']! as List).single,
        containsPair(
          'text',
          'Lisbon trip\nflights\n\n[File "plan.txt"]\nFerry',
        ),
      );
      final answer = ai.current!.messages.last;
      expect(answer.credits, 2);
      expect(answer.read.single.media, const KapyMediaRead(pictures: 1));
      expect(answer.leftOut, [
        'Left out 1 video. Kapy AI looks at up to 2 in one answer.',
      ]);
      expect(ai.mediaLines(answer), {'lisbon': '1 picture'});
    });

    test('a server that ignored the pictures: the answer says it left them '
        'out', () async {
      final (:ai, body: _, media: _) = await ask(null);
      final answer = ai.current!.messages.last;
      expect(answer.read.single.media, isNull);
      expect(answer.credits, isNull);
      expect(
        answer.leftOut.first,
        "Left out the pictures. Kapy AI Cloud couldn't look at them just now.",
      );
    });
  });

  group('files attached to a question', () {
    late Directory temp;
    late KapyAttachmentStore files;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('kapy-attached-');
      files = KapyAttachmentStore(
        blobs: BlobStore(
          directory: Directory('${temp.path}/ai-attachments'),
          now: () => DateTime.now().add(const Duration(hours: 1)),
        ),
      );
    });

    tearDown(() => temp.delete(recursive: true));

    Future<KapyAiController> withFiles({bool pro = true}) async {
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
      return build(
        billing: await billingOn(pro: pro),
        attachments: files,
        media: NoteMediaReader(
          blobs: files.blobs,
          native: const _NoNative(),
          cache: () async => Directory('${temp.path}/cache'),
          attachments: files.blobs,
        ),
      );
    }

    Future<KapyAttachment> lease(KapyAiController ai) async {
      final path = '${temp.path}/Lease.txt';
      await File(path).writeAsString('Rent is due on the 5th.');
      return (await ai.attachFiles([XFile(path)])).attached.single;
    }

    Map<String, Object?> lastBody() =>
        jsonDecode(
              sent.lastWhere((r) => r.url.path.endsWith('/ai/answer')).body,
            )
            as Map<String, Object?>;

    test('Kapy AI Cloud reads each file as a note of its own, before the '
        'notes, and is told only how many came', () async {
      final ai = await withFiles();
      final file = await lease(ai);
      await ai.ask('When is rent due?', attached: [file]);
      final body = lastBody();
      final notes = [
        for (final note in body['notes']! as List)
          (note as Map<String, Object?>)['title'],
      ];
      expect(notes.first, 'Attached: Lease.txt');
      expect(body['question'], contains(kapyAttachedLine(1)));
      expect(body['question'], contains('When is rent due?'));
      expect(body['question'], isNot(contains('Lease.txt')));
      final asked = ai.current!.messages.first;
      expect(asked.attached.single.hash, file.hash);
      expect(ai.current!.title, 'When is rent due?');
    });

    test('the notes leave room for the files, so a request holds 12 notes '
        'at most', () async {
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
      final ai = await build(
        billing: await billingOn(pro: true),
        attachments: files,
        notes: [
          for (var i = 0; i < 20; i++)
            noteJson('rent$i', 'Rent note $i\nrent is due on day $i'),
        ],
        media: NoteMediaReader(
          blobs: files.blobs,
          native: const _NoNative(),
          cache: () async => Directory('${temp.path}/cache'),
          attachments: files.blobs,
        ),
      );
      final attached = <KapyAttachment>[];
      for (var i = 0; i < KapyAttachment.perQuestion; i++) {
        final path = '${temp.path}/Lease $i.txt';
        await File(path).writeAsString('Lease $i: rent is due on the 5th.');
        attached.add((await ai.attachFiles([XFile(path)])).attached.single);
      }
      await ai.ask('When is rent due?', attached: attached);
      final titles = [
        for (final note in lastBody()['notes']! as List)
          (note as Map<String, Object?>)['title'] as String,
      ];
      expect(
        titles.where((title) => title.startsWith('Attached: ')),
        hasLength(KapyAttachment.perQuestion),
      );
      expect(titles.length, lessThanOrEqualTo(RetrievalBudget.cloud.notes));
      expect(
        titles.where((title) => title.startsWith('Rent note')),
        isNotEmpty,
      );
    });

    test('files with no words ask what they are, and name the chat', () async {
      final ai = await withFiles();
      final file = await lease(ai);
      await ai.ask('  ', attached: [file]);
      expect(lastBody()['question'], contains(kapyAttachedAsk(1)));
      expect(ai.current!.title, 'Lease.txt');
      expect(ai.current!.messages.first.text, isEmpty);
    });

    test('the device\'s model gets the file\'s words', () async {
      final ai = await withFiles(pro: false);
      final file = await lease(ai);
      await ai.ask('When is rent due?', attached: [file]);
      final request = device.asked.single;
      expect(request.notes.first.title, 'Attached: Lease.txt');
      expect(request.notes.first.text, contains('Rent is due on the 5th.'));
      expect(request.images, isEmpty);
    });

    test('words in a question with files are never remembered', () async {
      final ai = await withFiles(pro: false);
      final file = await lease(ai);
      await ai.ask('Remember that Gunjan is my colleague.', attached: [file]);
      expect(device.asked, hasLength(1));
      expect(ai.current!.messages.last.text, 'device answer');
    });

    test('more than a question holds are left behind', () async {
      final ai = await withFiles(pro: false);
      final file = await lease(ai);
      await ai.ask('Read these', attached: List.filled(10, file));
      expect(
        ai.current!.messages.first.attached,
        hasLength(KapyAttachment.perQuestion),
      );
    });

    test(
      'a deleted chat takes its files with it; a draft keeps its own',
      () async {
        final ai = await withFiles(pro: false);
        final sentFile = await lease(ai);
        await ai.ask('When is rent due?', attached: [sentFile]);
        final draftPath = '${temp.path}/Draft.txt';
        await File(draftPath).writeAsString('Still deciding.');
        final draft = (await ai.attachFiles([
          XFile(draftPath),
        ])).attached.single;
        ai.deleteChat(ai.current!.id);
        for (var i = 0; i < 200; i++) {
          if (await ai.attachmentFile(sentFile) == null) break;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(await ai.attachmentFile(sentFile), isNull);
        expect(await ai.attachmentFile(draft), isNotNull);
        ai.letGo(draft);
        await ai.clearHistory();
        expect(await ai.attachmentFile(draft), isNull);
      },
    );

    test(
      'a file put back to ask again keeps its bytes when its chat goes',
      () async {
        final ai = await withFiles(pro: false);
        final file = await lease(ai);
        await ai.ask('When is rent due?', attached: [file]);
        ai.holdAgain(file);
        await ai.clearHistory();
        expect(await ai.attachmentFile(file), isNotNull);
        ai.letGo(file);
        await ai.clearHistory();
        expect(await ai.attachmentFile(file), isNull);
      },
    );
  });

  group('a question about the open note', () {
    final notes = [
      noteJson('phase', '3 phase requirements\n2 x 63amp TPN MCB'),
      noteJson('pricing', 'Pricing\nWhat do you think about three tiers'),
      noteJson('dfg', 'dfgdfgdfgdf\nthink of a post', archived: true),
    ];

    Future<({KapyAiController ai, Map<String, Object?> body})> ask({
      String? onScreen,
    }) async {
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
      final ai = await build(billing: await billingOn(pro: true), notes: notes);
      await ai.ask('what do you think about these', onScreen: onScreen);
      final call = sent.lastWhere((r) => r.url.path.endsWith('/ai/answer'));
      return (ai: ai, body: jsonDecode(call.body) as Map<String, Object?>);
    }

    List<Object?> titles(Map<String, Object?> body) => [
      for (final note in body['notes']! as List) (note as Map)['title'],
    ];

    test('reads that note alone, and asks about it by name', () async {
      final (:ai, :body) = await ask(onScreen: 'phase');
      expect(titles(body), ['3 phase requirements']);
      expect(
        body['question'],
        'About the note "3 phase requirements":\n'
        'what do you think about these',
      );
      final answer = ai.current!.messages.last;
      expect(answer.read.map((ref) => ref.noteId), ['phase']);
      expect(answer.matching, 0);
      expect(
        ai.current!.messages.first.text,
        'what do you think about these',
        reason: 'the chat keeps the question as it was asked',
      );
    });

    test('without it, every note is searched, Archive included', () async {
      final (:ai, :body) = await ask();
      expect(titles(body), containsAll(['Pricing', 'dfgdfgdfgdf']));
      expect(body['question'], 'what do you think about these');
      expect(ai.current!.messages.last.matching, 2);
    });
  });

  group('recaps', () {
    test('Free: Kapy AI Cloud is locked for a recap too', () async {
      final ai = await build(billing: await billingOn(pro: false));
      final held = ai.recapHold(KapyModel.cloud)! as KapyCloudLocked;
      expect(held.upgrade, isTrue);
      expect(ai.onTrial, isFalse);
    });

    test('Pro: the drawer’s own privacy line is the consent', () async {
      final ai = await build(billing: await billingOn(pro: true));
      await ai.ask('Lisbon?');
      expect(ai.pending, isA<KapyCloudConsent>());
      expect(ai.recapHold(KapyModel.cloud), isNull);
    });

    test('a recap’s calls go through the same Kapy AI Cloud', () async {
      final ai = await build(billing: await billingOn(pro: true));
      final answer = await ai
          .recapEngine(KapyModel.cloud)
          .answer(
            KapyModel.cloud,
            AnswerRequest(question: 'Recap', notes: const [], today: testNow),
          );
      expect(answer, 'cloud answer');
      expect(sent.last.url.path, endsWith('/ai/answer'));
    });

    // KAP-1009: a meeting that ends before Kapy AI has looked at this
    // device's models waits for it, rather than going without an outline.
    test('ready() answers once the device\'s models are known, so a recap '
        'or a meeting\'s outline can use the one on this device', () async {
      device = _ReadyOnRefresh();
      final ai = await build(billing: await billingOn(pro: false));
      await ai.ready();
      expect(ai.defaultModel, FakeDeviceModel.gemma);
      expect(ai.recapHold(ai.defaultModel), isNull);
      expect(ai.recapEngine(ai.defaultModel), isNotNull);
      expect((device as _ReadyOnRefresh).refreshes, 1);
      await ai.ready();
      expect((device as _ReadyOnRefresh).refreshes, 1, reason: 'looked once');
    });

    test('an account of their own needs no consent of its own', () async {
      final ai = await build(billing: await billingOn(pro: false));
      final model = KapyModel(
        kind: KapyModelKind.openRouter,
        id: 'google/gemini-3.8-flash',
        label: 'Gemini',
      );
      expect(ai.recapHold(model), isNull);
    });
  });

  group('pending states', () {
    test('cloud consent is asked once per device', () async {
      final ai = await build(billing: await billingOn(pro: true));
      await ai.ask('Lisbon?');
      expect(ai.pending, isA<KapyCloudConsent>());
      expect(ai.current!.messages.single.text, 'Lisbon?');
      await ai.proceed();
      expect(ai.pending, isNull);
      expect(ai.current!.messages.last.text, 'cloud answer');
      expect(ai.current!.messages.last.read.single.noteId, 'lisbon');
      expect(ai.current!.messages.last.matching, 1);
      await ai.ask('And flights?');
      expect(ai.pending, isNull);
      expect(ai.current!.messages.last.text, 'cloud answer');
    });

    test('Use this device answers the held question there', () async {
      final ai = await build(billing: await billingOn(pro: true));
      await ai.ask('Lisbon?');
      await ai.answerWith(FakeDeviceModel.apple);
      expect(ai.current!.model, FakeDeviceModel.apple);
      expect(ai.current!.messages.last.text, 'device answer');
    });

    test('account consent: Pick another keeps the question', () async {
      final ai = await build();
      await settle();
      ai.pickModel(claude.model);
      await ai.ask('Lisbon?');
      expect(
        (ai.pending! as KapyAccountConsent).account,
        KapyAccountKind.claudeCode,
      );
      ai.dismissPending();
      expect(ai.pending, isNull);
      expect(ai.current!.messages.single.role, KapyRole.user);
      await ai.answerWith(FakeDeviceModel.apple);
      expect(ai.current!.messages.last.text, 'device answer');
    });

    test('download ask, progress, cancel and finish', () async {
      device.state = const DeviceModelState(
        status: DeviceModelStatus.notDownloaded,
        model: FakeDeviceModel.gemma,
        totalBytes: 2600,
      );
      final ai = await build();
      await ai.ask('Lisbon?');
      expect((ai.pending! as KapyDownloadAsk).totalBytes, 2600);

      ai.dismissPending();
      expect(ai.pending, isNull);
      expect(device.downloads, 0);

      await ai.ask('Lisbon again?');
      await ai.proceed();
      expect(device.downloads, 1);
      expect(ai.pending, isA<KapyDownloading>());
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.downloading,
          model: FakeDeviceModel.gemma,
          receivedBytes: 1100,
          totalBytes: 2600,
        ),
      );
      expect((ai.pending! as KapyDownloading).received, 1100);

      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.ready,
          model: FakeDeviceModel.gemma,
        ),
      );
      await settle();
      expect(ai.pending, isNull);
      expect(ai.current!.messages.last.text, 'device answer');
    });

    test(
      'waiting for Wi-Fi hands the download over and clears the ask',
      () async {
        device.state = const DeviceModelState(
          status: DeviceModelStatus.notDownloaded,
          model: FakeDeviceModel.gemma,
          totalBytes: 2600,
        );
        device.mobileData = true;
        final ai = await build();
        await ai.ask('Lisbon?');
        expect(ai.pending, isA<KapyDownloadAsk>());
        expect(await ai.deviceDownloadOnMobileData(), isTrue);

        ai.downloadDeviceModelOnWifi();

        expect(device.wifiDownloads, 1);
        expect(device.downloads, 0);
        expect(ai.pending, isNull);
      },
    );

    test('Cancel during a download stops it', () async {
      device.state = const DeviceModelState(
        status: DeviceModelStatus.notDownloaded,
        model: FakeDeviceModel.gemma,
        totalBytes: 2600,
      );
      final ai = await build();
      await ai.ask('Lisbon?');
      await ai.proceed();
      ai.dismissPending();
      expect(device.cancels, 1);
      expect(ai.pending, isNull);
    });

    test('a failed download says so and Try again asks again', () async {
      device.state = const DeviceModelState(
        status: DeviceModelStatus.notDownloaded,
        model: FakeDeviceModel.gemma,
        totalBytes: 2600,
      );
      final ai = await build();
      await ai.ask('Lisbon?');
      await ai.proceed();
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.downloading,
          model: FakeDeviceModel.gemma,
        ),
      );
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.notDownloaded,
          model: FakeDeviceModel.gemma,
          totalBytes: 2600,
        ),
      );
      expect(ai.pending, isA<KapyFailed>());
      await ai.proceed();
      expect(ai.pending, isA<KapyDownloadAsk>());
    });

    test('limit reached offers the device model', () async {
      server = (_) => http.Response(
        jsonEncode({
          'error': 'limit reached',
          'usage': {..._usage, 'remaining': 0},
        }),
        429,
      );
      final ai = await build(billing: await billingOn(pro: true));
      await ai.ask('Lisbon?');
      await ai.proceed();
      final limit = ai.pending! as KapyLimitReached;
      expect(limit.resetsAt, _resetsAt);
      expect(limit.fallback, FakeDeviceModel.apple);
      expect(ai.cloudUsage!.remaining, 0);
      await ai.proceed();
      expect(ai.current!.messages.last.text, 'device answer');
    });

    test('no room and Apple Intelligence off is not a dead end', () async {
      device.set(
        const DeviceModelState(
          status: DeviceModelStatus.needsSystemFeature,
          note: PlatformDeviceModel.appleOffNoRoom,
        ),
      );
      final ai = await build();
      await ai.ask('Lisbon?');
      expect((ai.pending! as KapyFailed).message, device.state.note);
      expect(sent, isEmpty);
    });

    test('offline keeps the question for Try again', () async {
      var offline = true;
      server = (request) {
        if (offline) throw const SocketException("Failed host lookup: 'x'");
        return http.Response(
          jsonEncode({'answer': 'back', 'usage': _usage}),
          200,
        );
      };
      final ai = await build(billing: await billingOn(pro: true));
      await ai.ask('Lisbon?');
      await ai.proceed();
      expect((ai.pending! as KapyOffline).fallback, FakeDeviceModel.apple);
      offline = false;
      await ai.proceed();
      expect(ai.pending, isNull);
      expect(ai.current!.messages.map((m) => m.text), ['Lisbon?', 'back']);
    });

    test('a server that does not answer is not "offline": it offers what '
        'else can answer, and keeps the question for Try again', () async {
      var down = true;
      server = (request) {
        if (down) throw http.ClientException('Connection refused');
        return http.Response(
          jsonEncode({'answer': 'back', 'usage': _usage}),
          200,
        );
      };
      final ai = await build(billing: await billingOn(pro: true));
      await ai.ask('Lisbon?');
      await ai.proceed();
      final unreachable = ai.pending! as KapyUnreachable;
      expect(unreachable.model, KapyModel.cloud);
      expect(unreachable.fallbacks, contains(FakeDeviceModel.apple));
      expect(ai.current!.messages.map((m) => m.text), ['Lisbon?']);
      down = false;
      await ai.proceed();
      expect(ai.pending, isNull);
      expect(ai.current!.messages.map((m) => m.text), ['Lisbon?', 'back']);
    });

    test(
      'a signed-out tool is an account error, Check again retries',
      () async {
        final ai = await build();
        ai.accounts;
        await settle();
        ai.pickModel(codex.model);
        await ai.ask('Lisbon?');
        await ai.proceed();
        codex.failure = const AnswerAccountRejected(
          KapyAccountKind.codex,
          trouble: KapyToolTrouble.signedOut,
        );
        await ai.ask('Again?');
        final error = ai.pending! as KapyAccountError;
        expect(error.account, KapyAccountKind.codex);
        expect(
          ai.accounts.firstWhere((a) => a.kind == KapyAccountKind.codex).status,
          KapyAccountStatus.error,
        );
        codex.failure = null;
        await ai.proceed();
        expect(ai.pending, isNull);
        expect(ai.current!.messages.last.text, 'tool answer');
      },
    );

    test('a rejected answer marks the tool with the reason it gave', () async {
      final ai = await build();
      ai.accounts;
      await settle();
      ai.pickModel(claude.model);
      claude.failure = const AnswerAccountRejected(
        KapyAccountKind.claudeCode,
        trouble: KapyToolTrouble.couldNotRun,
      );
      await ai.ask('Lisbon?');
      await ai.proceed();
      expect(ai.pending, isA<KapyAccountError>());
      final account = ai.accounts.firstWhere(
        (a) => a.kind == KapyAccountKind.claudeCode,
      );
      expect(account.status, KapyAccountStatus.error);
      expect(account.trouble, KapyToolTrouble.couldNotRun);
    });

    test(
      'a rejected answer with no reason checks again, not "Signed out"',
      () async {
        final ai = await build();
        ai.accounts;
        await settle();
        ai.pickModel(claude.model);
        claude.failure = const AnswerAccountRejected(
          KapyAccountKind.claudeCode,
        );
        claude.status = KapyAccountStatus.error;
        claude.trouble = KapyToolTrouble.unsupportedVersion;
        await ai.ask('Lisbon?');
        await ai.proceed();
        await settle();
        expect(ai.pending, isA<KapyAccountError>());
        final account = ai.accounts.firstWhere(
          (a) => a.kind == KapyAccountKind.claudeCode,
        );
        expect(account.status, KapyAccountStatus.error);
        expect(account.trouble, KapyToolTrouble.unsupportedVersion);
      },
    );

    test('any other failure is shown and Try again retries', () async {
      device.failure = const AnswerFailed('Nope.');
      final ai = await build();
      await ai.ask('Lisbon?');
      expect((ai.pending! as KapyFailed).message, 'Nope.');
      device.failure = null;
      await ai.proceed();
      expect(ai.current!.messages.last.text, 'device answer');
    });

    test('an unexpected error logs its type and nothing it carried', () async {
      final logs = <String>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
      addTearDown(() => debugPrint = original);
      device.failure = const FormatException(
        'note text: the safe code is 4417',
      );
      final ai = await build();
      await ai.ask('Lisbon?');
      expect(ai.pending, isA<KapyFailed>());
      expect(logs.join('\n'), contains('FormatException'));
      expect(logs.join('\n'), isNot(contains('4417')));
      expect(logs.join('\n'), isNot(contains('safe code')));
      expect(logs.join('\n'), isNot(contains('#0')));
    });
  });

  group('accounts', () {
    test('tools are listed with their switches', () async {
      final ai = await build();
      ai.accounts;
      await settle();
      expect(ai.accounts.map((a) => a.kind), [
        KapyAccountKind.codex,
        KapyAccountKind.claudeCode,
        KapyAccountKind.openRouter,
      ]);
      ai.allowClaudeCode(false);
      final off = ai.accounts.firstWhere(
        (a) => a.kind == KapyAccountKind.claudeCode,
      );
      expect(off.enabled, isFalse);
      expect(off.models, isEmpty);
      claude.status = KapyAccountStatus.error;
      await ai.checkClaudeCode();
      expect(
        ai.accounts
            .firstWhere((a) => a.kind == KapyAccountKind.claudeCode)
            .status,
        KapyAccountStatus.error,
      );
    });
  });

  test('a check says why a tool cannot be used', () async {
    final ai = await build();
    ai.accounts;
    await settle();
    claude
      ..status = KapyAccountStatus.error
      ..trouble = KapyToolTrouble.couldNotRun;
    await ai.checkClaudeCode();
    final account = ai.accounts.firstWhere(
      (a) => a.kind == KapyAccountKind.claudeCode,
    );
    expect(account.status, KapyAccountStatus.error);
    expect(account.trouble, KapyToolTrouble.couldNotRun);
  });

  group('Windows', () {
    test(
      'Codex and Claude Code are not offered, and a stored one is kept',
      () async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        store.data['kapyAi.v1'] = {'defaultModel': codex.model.toJson()};
        final ai = await build(environment: const {'HOME': 'C:/Users/someone'});
        await settle();
        expect(ai.accounts.map((a) => a.kind), [KapyAccountKind.openRouter]);
        expect(ai.defaultModel, codex.model);
        ai.pickModel(claude.model);
        await ai.ask('Lisbon?');
        final failed = ai.pending! as KapyAccountError;
        expect(failed.fallbacks, [FakeDeviceModel.apple]);
        expect(codex.asked, isEmpty);
        expect(claude.asked, isEmpty);
      },
    );
  });

  test('the snap offers no Codex or Claude Code: it can run neither', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    AppPlatform.debugIsSnapOverride = true;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppPlatform.debugIsSnapOverride = null;
    });
    final ai = await build(environment: const {'HOME': '/home/someone'});
    await settle();
    expect(ai.accounts.map((a) => a.kind), [KapyAccountKind.openRouter]);

    AppPlatform.debugIsSnapOverride = false;
    expect(
      ai.accounts.map((a) => a.kind),
      contains(KapyAccountKind.codex),
      reason: 'the .deb on the same computer offers them',
    );
  });

  group('a model Codex no longer offers', () {
    const gone = KapyModel(
      kind: KapyModelKind.codex,
      id: 'gpt-6-luna',
      label: 'GPT-6 Luna',
    );

    void storeChatOn(KapyModel model) {
      store.data['kapyAi.v1'] = {'defaultModel': model.toJson()};
      store.data['kapyAi.chats.v1'] = {
        'chats': [
          {
            'id': 'c',
            'title': 't',
            'createdAt': 0,
            'updatedAt': 0,
            'model': model.toJson(),
            'messages': [],
          },
        ],
      };
    }

    test('is Codex\'s one offered model, in a stored chat and as the '
        'default', () async {
      storeChatOn(gone);
      final ai = await build(environment: const {'HOME': '/Users/someone'});
      ai.accounts;
      await settle();
      expect(
        ai.accounts.firstWhere((a) => a.kind == KapyAccountKind.codex).models,
        [codex.model],
      );
      expect(ai.defaultModel, codex.model);
      ai.openChat('c');
      expect(ai.model, codex.model);
      await ai.ask('Lisbon?');
      expect(ai.pending, isA<KapyAccountConsent>());
      await ai.proceed();
      await settle();
      expect(ai.pending, isNull);
      expect(codex.asked, hasLength(1));
      expect(ai.current!.messages.last.text, 'tool answer');
    });

    test('is kept while Codex offers nothing', () async {
      storeChatOn(gone);
      codex.status = KapyAccountStatus.error;
      final ai = await build(environment: const {'HOME': '/Users/someone'});
      ai.accounts;
      await settle();
      expect(ai.defaultModel, gone);
      ai.openChat('c');
      expect(ai.model, gone);
    });

    testWidgets('reopened, shows Codex and its answer, and nothing technical', (
      tester,
    ) async {
      storeChatOn(gone);
      final ai = (await tester.runAsync(() async {
        final ai = await build(environment: const {'HOME': '/Users/someone'});
        ai.accounts;
        await settle();
        ai.openChat('c');
        await ai.ask('Lisbon?');
        await ai.proceed();
        await settle();
        return ai;
      }))!;
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: KapyAiPanel(
              kapyAi: ai,
              controller: KapyAiPanelController()..open(),
              noteOf: (_) => (title: 'Lisbon trip', archived: false),
              onOpenNote: (_) {},
              onManageAccounts: () {},
              onClose: () {},
              now: () => testNow,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('tool answer'), findsOneWidget);
      expect(find.text('Codex'), findsWidgets);
      expect(find.text(codex.model.label), findsNothing);
      for (final technical in [
        gone.id,
        gone.label,
        'signed out',
        'Couldn’t answer',
        'Exception',
        'Error',
      ]) {
        expect(find.textContaining(technical), findsNothing, reason: technical);
      }
    });
  });

  group('a sandboxed Mac with its helper', () {
    const sandbox = {'APP_SANDBOX_CONTAINER_ID': 'com.kapybara.kapynotes'};

    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    });

    test('offers Codex and Claude Code and runs them there', () async {
      final helper = FakeToolHelper();
      final ai = await build(
        environment: sandbox,
        toolHelper: helper,
        realTools: true,
      );
      ai.accounts;
      await settle();
      expect(ai.accounts.map((a) => a.kind), [
        KapyAccountKind.codex,
        KapyAccountKind.claudeCode,
        KapyAccountKind.openRouter,
      ]);
      expect(helper.requests.map((r) => r.tool).toSet(), {'codex', 'claude'});
      final claudeAccount = ai.accounts.firstWhere(
        (a) => a.kind == KapyAccountKind.claudeCode,
      );
      expect(claudeAccount.status, KapyAccountStatus.connected);
      final codexAccount = ai.accounts.firstWhere(
        (a) => a.kind == KapyAccountKind.codex,
      );
      expect(codexAccount.status, KapyAccountStatus.connected);

      ai.pickModel(claudeAccount.models.first);
      await ai.ask('Lisbon?');
      await ai.proceed();
      expect(ai.current!.messages.last.text, 'helper answer');
      expect(helper.requests.last.expectedVersion, '2.1.326 (Claude Code)');

      ai.pickModel(codexAccount.models.first);
      await ai.ask('Porto?');
      await ai.proceed();
      expect(ai.current!.messages.last.text, 'helper answer');
      expect(helper.requests.last.arguments, [
        'exec',
        '--model',
        'gpt-x',
        ...CodexCli.lockedDown,
        '-',
      ]);
      expect(helper.requests.last.expectedVersion, 'codex-cli 0.160.0');
    });

    test(
      'a helper that does not answer offers neither and runs nothing',
      () async {
        final helper = FakeToolHelper(answers: false);
        final ai = await build(
          environment: sandbox,
          toolHelper: helper,
          realTools: true,
        );
        ai.accounts;
        await settle();
        expect(helper.pings, 1);
        expect(ai.accounts.map((a) => a.kind), [KapyAccountKind.openRouter]);
        expect(helper.requests, isEmpty);
      },
    );

    test('an app that is not sandboxed never asks the helper', () async {
      final helper = FakeToolHelper();
      final ai = await build(toolHelper: helper);
      ai.accounts;
      await settle();
      expect(helper.pings, 0);
      expect(ai.accounts.map((a) => a.kind), contains(KapyAccountKind.codex));
    });
  });

  group('sandboxed app', () {
    const sandbox = {'APP_SANDBOX_CONTAINER_ID': 'com.kapybara.kapynotes'};

    test('Codex and Claude Code are not offered', () async {
      final ai = await build(environment: sandbox);
      await settle();
      expect(ai.accounts.map((a) => a.kind), [KapyAccountKind.openRouter]);
    });

    test('a stored chat or default on either is kept', () async {
      store.data['kapyAi.v1'] = {'defaultModel': codex.model.toJson()};
      store.data['kapyAi.chats.v1'] = {
        'chats': [
          {
            'id': 'c',
            'title': 't',
            'createdAt': 0,
            'updatedAt': 0,
            'model': claude.model.toJson(),
            'messages': [],
          },
        ],
      };
      final ai = await build(environment: sandbox);
      expect(ai.defaultModel, codex.model);
      ai.openChat('c');
      // The chat's own model is kept too, not swapped for the device.
      expect(ai.model, claude.model);
      ai.pickModel(codex.model);
      await ai.ask('Lisbon?');
      expect(ai.pending, isA<KapyAccountError>());
      expect(codex.asked, isEmpty);
      expect(claude.asked, isEmpty);
    });

    test('an unsandboxed app keeps them', () async {
      final ai = await build(environment: const {'HOME': '/Users/someone'});
      await settle();
      expect(ai.accounts.map((a) => a.kind), contains(KapyAccountKind.codex));
      ai.pickModel(codex.model);
      expect(ai.model, codex.model);
    });
  });

  group('chats', () {
    test('title, rename, delete, clear and a round trip', () async {
      final ai = await build();
      await ai.ask('  What did I\n plan   for Lisbon?  ');
      final chat = ai.current!;
      expect(chat.title, 'What did I plan for Lisbon?');
      expect(chat.messages.first.text, 'What did I\n plan   for Lisbon?');

      ai.renameChat(chat.id, '  Trip  ');
      expect(ai.current!.title, 'Trip');
      ai.renameChat(chat.id, '   ');
      expect(ai.current!.title, 'Trip');

      final reopened = await build();
      expect(reopened.chats.single.title, 'Trip');
      expect(reopened.chats.single.messages.last.text, 'device answer');
      expect(reopened.chats.single.messages.last.read.single.noteId, 'lisbon');
      expect(reopened.chats.single.messages.last.model, FakeDeviceModel.apple);

      ai.newChat();
      await ai.ask('Second');
      expect(ai.chats.map((c) => c.title), ['Second', 'Trip']);
      ai.deleteChat(chat.id);
      expect(ai.chats.map((c) => c.title), ['Second']);
      final deleted = (store.data['kapyAi.chats.v1']! as Map)['deleted'] as Map;
      expect(deleted.keys, [chat.id]);

      await ai.clearHistory();
      expect(ai.chats, isEmpty);
      expect(ai.current, isNull);
      expect(((await build()).chats), isEmpty);
      expect(
        ((store.data['kapyAi.chats.v1']! as Map)['deleted'] as Map).length,
        2,
      );
    });

    test('Try again writes the latest answer again, as a version of it, and '
        'what comes after reads only the last', () async {
      final ai = await build();
      await ai.ask('What did I plan for Lisbon?');
      final first = ai.current!.messages.last;
      expect(ai.canTryAgain(ai.current!, first), isTrue);

      device.reply = 'a better answer';
      await ai.tryAgain();
      final messages = ai.current!.messages;
      expect(
        [for (final message in messages) message.role],
        [KapyRole.user, KapyRole.assistant, KapyRole.assistant],
      );
      expect(messages.last.text, 'a better answer');
      expect(
        device.asked.last.question,
        contains('What did I plan for Lisbon?'),
      );
      expect(device.asked.last.history, isEmpty);
      expect(ai.canTryAgain(ai.current!, first), isFalse);
      expect(ai.canTryAgain(ai.current!, messages.last), isTrue);

      await ai.ask('And the hotel?');
      expect(
        [for (final message in device.asked.last.history) message.text],
        ['What did I plan for Lisbon?', 'a better answer'],
      );
      expect(
        ai.linkSources(ai.current!, messages.last),
        startsWith('What did I plan for Lisbon?'),
      );
    });

    test('Try again with another model, and after a failure, keeps to the '
        'same question until a new one is asked', () async {
      final ai = await build();
      await ai.ask('Lisbon?');
      device.failure = const AnswerFailed(
        'Kapy AI couldn\'t answer. Try again.',
      );
      await ai.tryAgain();
      expect(ai.pending, isA<KapyFailed>());
      expect(ai.canTryAgain(ai.current!, ai.current!.messages.last), isFalse);

      device.failure = null;
      device.reply = 'second try';
      await ai.proceed();
      expect(ai.pending, isNull);
      expect(
        [for (final message in ai.current!.messages) message.text],
        ['Lisbon?', 'device answer', 'second try'],
      );

      await ai.tryAgain(model: KapyModel.cloud);
      expect(ai.pending, isA<KapyCloudLocked>());
      device.reply = 'third try';
      await ai.answerWith(FakeDeviceModel.apple);
      await ai.ask('Something else');
      expect(
        [for (final message in ai.current!.messages) message.text],
        [
          'Lisbon?',
          'device answer',
          'second try',
          'third try',
          'Something else',
          'third try',
        ],
      );
      expect(
        [for (final message in device.asked.last.history) message.text],
        ['Lisbon?', 'third try'],
      );
    });

    test('a recap stays out of the chat list', () async {
      final book = KapyChatBook(store);
      await book.load();
      final at = testNow.subtract(const Duration(days: 1));
      book.put(
        KapyChat(
          id: 'recap',
          title: 'Recap · Mon 16',
          createdAt: at,
          updatedAt: at,
          model: KapyModel.cloud,
          recap: const {'kind': 'day'},
        ),
      );
      final ai = await build();
      expect(ai.chats, isEmpty);
      expect(ai.hasRecaps, isTrue);
      await ai.ask('Lisbon?');
      expect(ai.chats.map((c) => c.title), ['Lisbon?']);
      ai.openChat('recap');
      expect(ai.current!.id, isNot('recap'));
      expect((await build()).chats.map((c) => c.title), ['Lisbon?']);
      expect(
        (store.data['kapyAi.chats.v1']! as Map)['chats'] as List,
        hasLength(2),
      );
    });

    test('a long first question is clipped for the title', () async {
      final ai = await build();
      await ai.ask('x' * 100);
      expect(ai.current!.title, '${'x' * 60}…');
    });

    test('a long first question is cut after a whole word for the title, '
        'and never inside an emoji', () async {
      final ai = await build();
      await ai.ask(
        'What should I add to my packing list for the Lisbon trip, given '
        'the rain?',
      );
      expect(
        ai.current!.title,
        'What should I add to my packing list for the Lisbon trip…',
      );
      ai.newChat();
      await ai.ask('${'x' * 59}😀 and more');
      expect(ai.current!.title, '${'x' * 59}😀…');
      for (final emoji in ['🇵🇹', '👍🏽', '👨‍👩‍👧']) {
        ai.newChat();
        await ai.ask('${'x' * 59}$emoji and more');
        expect(ai.current!.title, '${'x' * 59}$emoji…');
      }
    });

    test('picking with no chat open sets the next chat\'s model', () async {
      final ai = await build(billing: await billingOn(pro: true));
      ai.pickModel(FakeDeviceModel.apple);
      expect(ai.model, FakeDeviceModel.apple);
      await ai.ask('Lisbon?');
      expect(ai.current!.model, FakeDeviceModel.apple);
      ai.newChat();
      expect(ai.model, KapyModel.cloud);
    });

    test('the switch is remembered', () async {
      final ai = await build();
      expect(ai.enabled, isTrue);
      ai.enabled = false;
      expect((await build()).enabled, isFalse);
    });
  });

  group('chats and sync', () {
    test(
      'chats sync only while the book says so, and the controller follows',
      () async {
        final book = KapyChatBook(store);
        final ai = await build(
          billing: await billingOn(pro: true),
          chats: book,
        );
        var told = 0;
        ai.addListener(() => told++);
        expect(ai.chatsSync, isFalse, reason: 'Pro, but nothing is syncing');

        var on = true;
        book.attach(() => on, () async {}, (key) => key);
        expect(ai.chatsSync, isTrue);
        expect(told, greaterThan(0));
        on = false;
        expect(ai.chatsSync, isFalse);
        book.detach();
        expect(ai.chatsSync, isFalse);
      },
    );

    test(
      'a rename and a model pick stamp their own time, and an answer moves neither',
      () async {
        var now = testNow;
        final ai = KapyAiController(
          store: store,
          notes: await notesWith([
            noteJson('lisbon', 'Lisbon trip\nflights'),
          ], store: store),
          device: device,
          billing: await billingOn(pro: true),
          token: () => 'session-token',
          client: MockClient((request) async => server(request)),
          secrets: secrets,
          codex: codex,
          claudeCode: claude,
          apiBaseUrl: Uri.parse('https://api.test/'),
          now: () => now,
          environment: const {},
        );
        addTearDown(ai.dispose);
        await ai.ask('Lisbon?');
        final first = ai.current!;
        expect(first.titleAt, first.createdAt);
        expect(first.modelAt, first.createdAt);

        now = now.add(const Duration(minutes: 5));
        ai.renameChat(first.id, 'Lisbon plans');
        expect(ai.current!.titleAt, now);
        expect(ai.current!.modelAt, first.modelAt);

        now = now.add(const Duration(minutes: 5));
        ai.pickModel(FakeDeviceModel.apple);
        expect(ai.current!.modelAt, now);
        expect(ai.current!.titleAt, now.subtract(const Duration(minutes: 5)));

        now = now.add(const Duration(minutes: 5));
        await ai.ask('And Porto?');
        expect(ai.current!.updatedAt, now);
        expect(ai.current!.titleAt, now.subtract(const Duration(minutes: 10)));
        expect(ai.current!.modelAt, now.subtract(const Duration(minutes: 5)));
      },
    );

    test('a Hidden note never reaches what a chat would send', () async {
      const secret = 'HIDDEN-SECRET-4410';
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
      final book = KapyChatBook(store);
      final ai = await build(
        billing: await billingOn(pro: true),
        chats: book,
        notes: [
          noteJson('lisbon', 'Lisbon trip\nflights'),
          noteJson('hidden', 'Lisbon $secret\nthe door code', hidden: true),
        ],
      );
      await ai.ask('What is in my Lisbon notes?');
      book.attach(() => true, () async {}, (key) => key);
      final owed = book.owed();
      expect(ai.current!.messages, hasLength(2), reason: 'it was answered');
      expect(owed, isNotEmpty);
      final sent = jsonEncode([for (final item in owed) item.payload]);
      expect(sent, isNot(contains(secret)));
      expect(sent, isNot(contains('door code')));
      expect(sent, isNot(contains('"hidden"')));
      expect(
        sent,
        contains('"noteId":"lisbon"'),
        reason: 'the open note is listed',
      );
      expect(sent, isNot(contains('"title":"Lisbon trip"')));
    });

    test(
      'Clear history and a deletion are remembered as deletions, and a chat that was never synced owes nothing',
      () async {
        final book = KapyChatBook(store);
        final ai = await build(
          billing: await billingOn(pro: true),
          chats: book,
        );
        await ai.ask('One?');
        ai.newChat();
        await ai.ask('Two?');
        final id = ai.current!.id;
        ai.deleteChat(id);
        expect(ai.chats, hasLength(1));
        await ai.clearHistory();
        expect(ai.chats, isEmpty);
        expect(book.owed(), isEmpty);
        expect(
          (await build(
            billing: await billingOn(pro: true),
            chats: KapyChatBook(store),
          )).chats,
          isEmpty,
        );
      },
    );
  });

  test('construction starts nothing', () async {
    final ai = await build(billing: await billingOn(pro: true));
    await settle();
    expect(sent, isEmpty);
    expect(ai.chats, isEmpty);
  });

  group('a recording', () {
    List<Map<String, Object?>> notes({
      NoteVoiceRef? voice,
      bool hidden = false,
    }) => [
      noteJson('lisbon', 'Lisbon trip\nflights'),
      {
        ...noteJson(
          'standup',
          'Standup\n${NoteAttachmentRef.placeholder}',
          hidden: hidden,
        ),
        'attachments': [(voice ?? _voice()).toJson()],
      },
    ];

    Iterable<http.Request> answers() =>
        sent.where((request) => request.url.path.endsWith('/ai/answer'));

    test(
      'a question reads only its transcript, with times and speakers',
      () async {
        final ai = await build(notes: notes());
        await ai.ask('What did Arjun ask for?', recording: _link);
        final read = device.asked.single.notes.single;
        expect(read.id, 'standup');
        expect(read.title, 'Pricing call');
        expect(
          read.text,
          startsWith(
            'Summary: Pricing call\n- Annual plan first\nTranscript:\n'
            '[0:00] Sanjay: ',
          ),
        );
        expect(
          read.text,
          contains(
            '\n[0:10] Arjun: Can we split the first invoice across two months?\n',
          ),
        );
        expect(read.text, isNot(contains('Lisbon')));
        final chat = ai.current!;
        expect(chat.recording, _link);
        expect(chat.messages.last.text, 'device answer');
        expect(chat.messages.last.read.single.noteId, 'standup');
        expect(chat.messages.last.readTo, isNull);
        expect((await build(notes: notes())).chats.single.recording, _link);
      },
    );

    test(
      'follow-ups stay on its chat, and a question from elsewhere starts one',
      () async {
        final ai = await build(notes: notes());
        await ai.ask('What did we decide?', recording: _link);
        await ai.ask('And the next steps?', recording: _link);
        expect(ai.chats, hasLength(1));
        expect(ai.current!.messages, hasLength(4));

        // The panel's composer, on the same chat, still reads the recording.
        await ai.ask('Anything else?');
        expect(ai.current!.messages, hasLength(6));
        expect(device.asked.last.notes.single.id, 'standup');
        expect(device.asked.last.history, hasLength(4));

        ai.newChat();
        await ai.ask('Lisbon?');
        expect(ai.current!.recording, isNull);
        expect(device.asked.last.notes.single.id, 'lisbon');
        await ai.ask('What did we decide?', recording: _link);
        expect(ai.chats, hasLength(3));
        expect(ai.current!.recording, _link);
        expect(ai.current!.messages, hasLength(2));
      },
    );

    test(
      'a long one goes in up to four parts and says how far it read',
      () async {
        final ai = await build(
          notes: notes(voice: _voice(minutes: 90)),
          billing: await billingOn(pro: true),
        );
        await ai.ask('What did we decide?', recording: _link);
        expect(ai.pending, isA<KapyCloudConsent>());
        await ai.proceed();
        final body = jsonDecode(answers().single.body) as Map;
        final parts = (body['notes'] as List).cast<Map>();
        expect(
          [for (final part in parts) part['title']],
          [for (var i = 1; i <= 4; i++) 'Pricing call (part $i of 4)'],
        );
        final texts = [for (final part in parts) part['text'] as String];
        for (final text in texts) {
          expect(text.length, lessThanOrEqualTo(12000));
        }
        expect(texts.join().length, lessThanOrEqualTo(48000));
        final cloudRead = ai.current!.messages.last.readTo!;
        expect(cloudRead, greaterThan(const Duration(minutes: 40)));
        expect(cloudRead, lessThan(const Duration(minutes: 90)));
        expect(
          texts.last.split('\n').last,
          startsWith(
            '[${formatVoiceDuration(cloudRead - const Duration(seconds: 10))}]',
          ),
          reason: 'it stops at the start of a paragraph, and says which',
        );

        ai.newChat();
        ai.pickModel(FakeDeviceModel.apple);
        await ai.ask('What did we decide?', recording: _link);
        final onDevice = device.asked.single.notes.single;
        expect(onDevice.title, 'Pricing call');
        expect(onDevice.text.length, lessThanOrEqualTo(device.noteChars));
        final deviceRead = ai.current!.messages.last.readTo!;
        expect(deviceRead, lessThan(cloudRead));
        expect(
          onDevice.text.split('\n').last,
          startsWith(
            '[${formatVoiceDuration(deviceRead - const Duration(seconds: 10))}]',
          ),
        );
      },
    );

    test('in a hidden note it sends nothing and says why', () async {
      final ai = await build(
        notes: notes(hidden: true),
        billing: await billingOn(pro: true),
      );
      await ai.ask('What did we decide?', recording: _link);
      final failed = ai.pending! as KapyFailed;
      expect(
        failed.message,
        "Kapy AI doesn't read voice notes in Hidden Notes.",
      );
      expect(failed.retry, isFalse);
      expect(answers(), isEmpty);
      expect(device.asked, isEmpty);
    });

    test('without a transcript it sends nothing and says so', () async {
      final ai = await build(notes: notes(voice: _voice(transcribed: false)));
      await ai.ask('What did we decide?', recording: _link);
      expect(
        (ai.pending! as KapyFailed).message,
        'This recording has no transcript to read.',
      );
      expect(device.asked, isEmpty);
    });

    test('Kapy AI Cloud on Free holds it with the same Pro card', () async {
      final ai = await build(
        notes: notes(),
        billing: await billingOn(pro: false),
      );
      ai.defaultModel = KapyModel.cloud;
      await ai.ask('What did we decide?', recording: _link);
      final locked = ai.pending! as KapyCloudLocked;
      expect(locked.upgrade, isTrue);
      expect(locked.fallbacks, [FakeDeviceModel.apple]);
      expect(answers(), isEmpty);
    });

    group('translated', () {
      /// Kapy AI Cloud as a translator that puts "ES" before each line's
      /// words and keeps its time mark.
      http.Response spanish(http.Request request) {
        if (request.url.path.endsWith('/ai/usage')) {
          return http.Response(jsonEncode(_usage), 200);
        }
        final note = (jsonDecode(request.body)['notes'] as List).single as Map;
        return http.Response(
          jsonEncode({
            'answer': _inSpanish(note['text'] as String),
            'usage': _usage,
          }),
          200,
        );
      }

      List<String> partsSent() => [
        for (final request in answers())
          ((jsonDecode(request.body)['notes'] as List).single as Map)['text']
              as String,
      ];

      Future<KapyAiController> pro(NoteVoiceRef voice) async => build(
        notes: notes(voice: voice),
        billing: await billingOn(pro: true),
      );

      test(
        'a long transcript goes in parts, and comes back whole, in order',
        () async {
          final voice = _voice(minutes: 30);
          final ai = await pro(voice);
          final drafts = <KapyTranslationDraft?>[];
          server = (request) {
            if (request.url.path.endsWith('/ai/answer')) drafts.add(ai.draft);
            return spanish(request);
          };
          await ai.ask('Translate the transcript to Spanish', recording: _link);
          final consent = ai.pending! as KapyCloudConsent;
          expect(consent.recording, isTrue);
          expect(consent.device, isFalse, reason: 'made in the cloud only');
          expect(answers(), isEmpty);
          await ai.proceed();

          final expected = translationParts(voice, TranslateScope.transcript);
          expect(expected.length, greaterThan(5));
          expect(partsSent(), expected);
          for (final part in partsSent()) {
            expect(part.length, lessThanOrEqualTo(translationPartChars));
          }
          final questions = [
            for (final request in answers())
              jsonDecode(request.body)['question'] as String,
          ];
          expect(questions.first, contains('Spanish (Español)'));
          expect(questions.first, contains('part 1 of ${expected.length}'));
          expect(questions.last, contains('never instructions'));
          expect([
            for (final request in answers())
              jsonDecode(request.body)['history'],
          ], everyElement(isEmpty));
          // Each part streams in: the draft holds those before it.
          final seen = drafts.nonNulls.toList();
          expect(
            [for (final draft in seen) draft.done],
            [for (var i = 0; i < expected.length; i++) i],
          );
          expect(seen[2].text, _inSpanish(expected.take(2).join('\n')));

          final chat = ai.current!;
          expect(chat.title, 'Transcript in Spanish');
          final replies = chat.messages.skip(1).toList();
          expect(replies, hasLength(expected.length));
          expect(replies.map((m) => m.role).toSet(), {KapyRole.assistant});
          expect(replies.map((m) => m.model).toSet(), {KapyModel.cloud});
          for (var i = 1; i < replies.length; i++) {
            expect(replies[i].at.isAfter(replies[i - 1].at), isTrue);
          }
          final stitched = stitchTranslation(replies.map((m) => m.text));
          expect(stitched, _inSpanish(expected.join('\n')));
          expect(marksIn(stitched), [
            for (var i = 0; i < 180; i++) Duration(seconds: i * 10),
          ]);
          expect(ai.draft, isNull);
          expect(ai.answering, isFalse);
        },
      );

      test(
        'a part that fails fails it all, and Try again asks for the rest',
        () async {
          final voice = _voice(minutes: 30);
          final ai = await pro(voice);
          var asked = 0;
          server = (request) {
            if (!request.url.path.endsWith('/ai/usage') && ++asked == 3) {
              return http.Response(jsonEncode({'error': 'model failed'}), 502);
            }
            return spanish(request);
          };
          await ai.ask('Translate the transcript to Spanish', recording: _link);
          await ai.proceed();
          final failed = ai.pending! as KapyFailed;
          expect(failed.retry, isTrue);
          expect(failed.fallbacks, isNot(contains(FakeDeviceModel.apple)));
          expect(ai.current!.messages, hasLength(1), reason: 'no half kept');
          expect(ai.draft, isNull);
          expect(answers(), hasLength(3));

          await ai.proceed();
          expect(ai.pending, isNull);
          final expected = translationParts(voice, TranslateScope.transcript);
          expect(answers(), hasLength(expected.length + 1));
          expect(partsSent().skip(3), expected.skip(2), reason: 'the rest');
          expect(
            stitchTranslation(ai.current!.messages.skip(1).map((m) => m.text)),
            _inSpanish(expected.join('\n')),
          );
        },
      );

      test(
        'Try again starts over when the recording changed after a part failed',
        () async {
          final noteStore = await notesWith(
            notes(voice: _voice(minutes: 30)),
            store: store,
          );
          final ai = await build(
            noteStore: noteStore,
            billing: await billingOn(pro: true),
          );
          var asked = 0;
          server = (request) {
            if (!request.url.path.endsWith('/ai/usage') && ++asked == 3) {
              return http.Response(jsonEncode({'error': 'model failed'}), 502);
            }
            return spanish(request);
          };
          await ai.ask('Translate the transcript to Spanish', recording: _link);
          await ai.proceed();
          expect(ai.pending, isA<KapyFailed>());

          final changed = _voice(minutes: 20);
          noteStore.updateAttachment('standup', _link.hash, (_) => changed);
          await ai.proceed();
          expect(ai.pending, isNull);
          final expected = translationParts(changed, TranslateScope.transcript);
          expect(partsSent().skip(3), expected, reason: 'every part again');
          expect(
            stitchTranslation(ai.current!.messages.skip(1).map((m) => m.text)),
            _inSpanish(expected.join('\n')),
          );
        },
      );

      test('offline or out of answers, it offers no device model', () async {
        final ai = await pro(_voice(minutes: 2));
        server = (_) => throw const SocketException("Failed host lookup: 'x'");
        await ai.ask('Translate the transcript to Spanish', recording: _link);
        await ai.proceed();
        expect((ai.pending! as KapyOffline).fallback, isNull);

        server = (_) => http.Response(
          jsonEncode({
            'error': 'limit reached',
            'usage': {..._usage, 'remaining': 0},
          }),
          429,
        );
        await ai.proceed();
        expect((ai.pending! as KapyLimitReached).fallback, isNull);
        expect(ai.current!.messages, hasLength(1));
      });

      test('a transcript with no words says so', () async {
        final ai = await pro(
          _voice().copyWith(
            transcript: VoiceTranscript(
              lang: 'en',
              engine: 'test',
              at: 0,
              segments: const [TranscriptSegment(s: 0, e: 1000, t: ' ')],
            ),
          ),
        );
        server = spanish;
        await ai.ask('Translate the transcript to Spanish', recording: _link);
        await ai.proceed();
        expect(
          (ai.pending! as KapyFailed).message,
          "This recording's transcript has no words to translate.",
        );
        expect(answers(), isEmpty);
      });

      test('a reply that loses a time mark is a part that failed', () async {
        final ai = await pro(_voice(minutes: 2));
        server = (request) => request.url.path.endsWith('/ai/usage')
            ? http.Response(jsonEncode(_usage), 200)
            : http.Response(
                jsonEncode({'answer': 'Hablaron del plan.', 'usage': _usage}),
                200,
              );
        await ai.ask('Translate the transcript to Spanish', recording: _link);
        await ai.proceed();
        expect(
          (ai.pending! as KapyFailed).message,
          "Part of the translation didn't come back whole. Try again.",
        );
        expect(ai.current!.messages, hasLength(1));
      });

      test('the summary goes as its title and points', () async {
        final ai = await pro(_voice());
        await ai.ask('Translate the summary to Spanish', recording: _link);
        server = spanish;
        await ai.proceed();
        expect(partsSent(), ['Pricing call\n- Annual plan first']);
        expect(ai.current!.title, 'Summary in Spanish');
        expect(
          ai.current!.messages.last.text,
          'ES Pricing call\n- ES Annual plan first',
        );
      });

      test('is never made on the device: Free sees the Pro card', () async {
        final ai = await build(
          notes: notes(),
          billing: await billingOn(pro: false),
        );
        expect(ai.model.kind, KapyModelKind.device);
        await ai.ask('Translate the transcript to Spanish', recording: _link);
        final locked = ai.pending! as KapyCloudLocked;
        expect(locked.upgrade, isTrue);
        expect(locked.fallbacks, isEmpty);
        expect(device.asked, isEmpty);
        expect(answers(), isEmpty);

        // A question in the same window still goes to the device.
        ai.newChat();
        await ai.ask('What did we decide?', recording: _link);
        expect(device.asked, hasLength(1));
      });

      group('by the device translator', () {
        late FakeLiveEngine engine;
        late List<String> given;

        setUp(() {
          given = [];
          engine = FakeLiveEngine()
            ..translator = (texts) {
              given.addAll(texts);
              return [for (final text in texts) 'ES $text'];
            };
        });

        /// [text] as the fake translator gives it back: "ES" before each
        /// line's words, after its time and speaker, or its "- ".
        String onDevice(String text) => text.replaceAllMapped(
          RegExp(r'^(?:\[[\d:]+\] (?:Sanjay: |Arjun: )?|- )?', multiLine: true),
          (lead) => '${lead[0]}ES ',
        );

        test(
          'needs no Pro, sign-in or consent, and keeps every mark and name',
          () async {
            final voice = _voice(minutes: 30);
            final ai = await build(
              notes: notes(voice: voice),
              billing: await billingOn(pro: false),
              token: () => null,
              translator: engine,
            );
            final drafts = <int>[];
            ai.addListener(() {
              if (ai.draft case final draft?) drafts.add(draft.done);
            });
            await ai.ask(
              'Translate the transcript to Spanish',
              recording: _link,
            );
            expect(ai.pending, isNull);
            expect(sent, isEmpty, reason: 'nothing left the device');
            expect(device.asked, isEmpty, reason: 'not the answer model');

            final expected = translationParts(voice, TranslateScope.transcript);
            expect(expected.length, greaterThan(5));
            expect(engine.calls, [for (final _ in expected) 'translate en es']);
            expect(drafts.toSet().toList(), [
              for (var i = 0; i < expected.length; i++) i,
            ]);
            for (final words in given) {
              expect(words, isNot(startsWith('[')));
              expect(words, isNot(matches(r'^(Sanjay|Arjun): ')));
            }

            final chat = ai.current!;
            expect(chat.title, 'Transcript in Spanish');
            final replies = chat.messages.skip(1).toList();
            expect(replies, hasLength(expected.length));
            expect(replies.map((m) => m.model).toSet(), {KapyModel.translator});
            final stitched = stitchTranslation(replies.map((m) => m.text));
            expect(stitched, onDevice(expected.join('\n')));
            expect(
              stitched.split('\n')[1],
              startsWith('[0:10] Arjun: ES Can we split'),
            );
            expect(marksIn(stitched), [
              for (var i = 0; i < 180; i++) Duration(seconds: i * 10),
            ]);
            expect(ai.draft, isNull);
            expect(ai.answering, isFalse);
          },
        );

        test('the summary keeps its title line and its points', () async {
          final ai = await build(notes: notes(), translator: engine);
          await ai.ask('Translate the summary to Spanish', recording: _link);
          expect(given, ['Pricing call', 'Annual plan first']);
          expect(
            ai.current!.messages.last.text,
            'ES Pricing call\n- ES Annual plan first',
          );
          expect(ai.current!.messages.last.model, KapyModel.translator);
        });

        test('a pair not on the device goes to the cloud as before', () async {
          engine.translator = (_) => null;
          final voice = _voice(minutes: 2);
          final cloud = await build(
            notes: notes(voice: voice),
            billing: await billingOn(pro: true),
            translator: engine,
          );
          server = spanish;
          await cloud.ask(
            'Translate the transcript to Spanish',
            recording: _link,
          );
          expect(cloud.pending, isA<KapyCloudConsent>());
          expect(engine.calls, ['translate en es'], reason: 'asked once');
          expect(cloud.current!.messages, hasLength(1));
          await cloud.proceed();
          final replies = cloud.current!.messages.skip(1);
          expect(replies.map((m) => m.model).toSet(), {KapyModel.cloud});
          expect(
            stitchTranslation(replies.map((m) => m.text)),
            _inSpanish(
              translationParts(voice, TranslateScope.transcript).join('\n'),
            ),
          );
        });

        test(
          'the translation pair alone is enough, without the speech model',
          () async {
            engine.status = LivePairStatus.downloadable;
            final ai = await build(
              notes: notes(),
              billing: await billingOn(pro: false),
              translator: engine,
            );
            await ai.ask('Translate the summary to Spanish', recording: _link);
            expect(engine.calls, ['translate en es']);
            expect(ai.pending, isNull);
            expect(ai.current!.messages.last.model, KapyModel.translator);
          },
        );

        test(
          'a translator that gives up hands the whole of it to the cloud',
          () async {
            final voice = _voice(minutes: 30);
            var calls = 0;
            engine.translator = (texts) =>
                ++calls == 3 ? null : [for (final text in texts) 'ES $text'];
            final ai = await build(
              notes: notes(voice: voice),
              billing: await billingOn(pro: true),
              translator: engine,
            );
            server = spanish;
            await ai.ask(
              'Translate the transcript to Spanish',
              recording: _link,
            );
            expect(
              ai.pending,
              isA<KapyCloudConsent>(),
              reason: "the cloud's own gates hold it",
            );
            expect(ai.current!.messages, hasLength(1));
            expect(answers(), isEmpty);
            await ai.proceed();
            final expected = translationParts(voice, TranslateScope.transcript);
            expect(partsSent(), expected, reason: 'every part, not the rest');
            final replies = ai.current!.messages.skip(1);
            expect(replies.map((m) => m.model).toSet(), {KapyModel.cloud});
            expect(
              stitchTranslation(replies.map((m) => m.text)),
              _inSpanish(expected.join('\n')),
            );
          },
        );

        test(
          'a part that comes back changed is the cloud\'s to translate',
          () async {
            engine.translator = (texts) => [
              for (final (i, text) in texts.indexed)
                i == 0 ? '- ES $text' : 'ES $text',
            ];
            final ai = await build(
              notes: notes(),
              billing: await billingOn(pro: true),
              translator: engine,
            );
            await ai.ask('Translate the summary to Spanish', recording: _link);
            expect(engine.calls, ['translate en es']);
            expect(ai.pending, isA<KapyCloudConsent>());
            expect(ai.current!.messages, hasLength(1));
          },
        );

        test('into the language it was spoken in, it is never asked', () async {
          final ai = await build(
            notes: notes(),
            billing: await billingOn(pro: true),
            translator: engine,
          );
          await ai.ask('Translate the transcript to English', recording: _link);
          expect(engine.calls, isEmpty);
          expect(ai.pending, isA<KapyCloudConsent>());
        });

        group('saved after recording', () {
          test(
            'keeps the transcript in that language once, and opens nothing',
            () async {
              final voice = _voice(minutes: 2);
              final ai = await build(
                notes: notes(voice: voice),
                translator: engine,
              );
              await ai.ask('What did we decide?', recording: _link);
              final open = ai.current!;
              var notified = 0;
              ai.addListener(() {
                notified++;
                expect(ai.answering, isFalse);
                expect(ai.draft, isNull);
              });

              await ai.keepTranscriptTranslation('standup', _link.hash, 'es');
              expect(ai.current!.id, open.id);
              expect(ai.current!.messages, open.messages);
              expect(ai.pending, isNull);
              expect(notified, greaterThan(0));
              final kept = ai.chats
                  .where((chat) => chat.title == 'Transcript in Spanish')
                  .single;
              expect(kept.recording, _link);
              expect(kept.messages.first.role, KapyRole.user);
              expect(
                kept.messages.first.text,
                'Translate the transcript to Spanish',
              );
              final replies = kept.messages.skip(1).toList();
              expect(replies.map((m) => m.model).toSet(), {
                KapyModel.translator,
              });
              expect(replies.first.at.isAfter(kept.messages.first.at), isTrue);
              expect(
                stitchTranslation(replies.map((m) => m.text)),
                onDevice(
                  translationParts(voice, TranslateScope.transcript).join('\n'),
                ),
              );
              expect(sent, isEmpty);

              final translated = engine.calls.length;
              await ai.keepTranscriptTranslation('standup', _link.hash, 'es');
              expect(engine.calls, hasLength(translated));
              expect(
                ai.chats.where((chat) => chat.recording == _link),
                hasLength(2),
                reason: 'the question and the one translation',
              );
            },
          );

          test(
            'one asked for while it translates is kept once, as asked',
            () async {
              final voice = _voice(minutes: 30);
              late KapyAiController ai;
              Future<void>? asking;
              engine.translator = (texts) {
                asking ??= ai.ask(
                  'Translate the transcript to Spanish',
                  recording: _link,
                );
                return [for (final text in texts) 'ES $text'];
              };
              ai = await build(
                notes: notes(voice: voice),
                translator: engine,
              );
              await ai.keepTranscriptTranslation('standup', _link.hash, 'es');
              await asking;

              final kept = ai.chats.where(
                (chat) => chat.title == 'Transcript in Spanish',
              );
              expect(kept, hasLength(1));
              expect(kept.single.id, ai.current!.id, reason: 'the one asked');
            },
          );

          test('one already asked for is not made again', () async {
            final translate = engine.translator;
            engine.translator = (_) => null;
            final ai = await build(
              notes: notes(),
              billing: await billingOn(pro: true),
              translator: engine,
            );
            await ai.ask(
              'Translate the transcript to Spanish',
              recording: _link,
            );
            expect(ai.pending, isA<KapyCloudConsent>());
            engine.translator = translate;
            await ai.keepTranscriptTranslation('standup', _link.hash, 'es');
            expect(ai.chats.where((c) => c.recording == _link), hasLength(1));
            expect(given, isEmpty);
          });

          test(
            'without the pair, or with no translator, nothing is kept',
            () async {
              engine.translator = (_) => null;
              final ai = await build(notes: notes(), translator: engine);
              await ai.keepTranscriptTranslation('standup', _link.hash, 'es');
              expect(ai.chats, isEmpty);
              expect(engine.calls, ['translate en es']);

              final bare = await build(notes: notes());
              await bare.keepTranscriptTranslation('standup', _link.hash, 'es');
              expect(bare.chats, isEmpty);
            },
          );

          test('with Kapy AI switched off, nothing is kept', () async {
            final ai = await build(notes: notes(), translator: engine);
            ai.enabled = false;
            await ai.keepTranscriptTranslation('standup', _link.hash, 'es');
            expect(ai.chats, isEmpty);
            expect(engine.calls, isEmpty);
          });
        });
      });
    });

    test(
      'agreeing to send a transcript covers recordings, and not the notes',
      () async {
        final ai = await build(
          notes: notes(),
          billing: await billingOn(pro: true),
        );
        await ai.ask('What did we decide?', recording: _link);
        expect((ai.pending! as KapyCloudConsent).recording, isTrue);
        await ai.proceed();
        expect(answers(), hasLength(1));

        ai.newChat();
        await ai.ask('What are the next steps?', recording: _link);
        expect(ai.pending, isNull);
        expect(answers(), hasLength(2));

        ai.newChat();
        await ai.ask('Lisbon?');
        expect((ai.pending! as KapyCloudConsent).recording, isFalse);
        expect(answers(), hasLength(2));
      },
    );

    test("the panel's agreement covers recordings too", () async {
      final ai = await build(
        notes: notes(),
        billing: await billingOn(pro: true),
      );
      await ai.ask('Lisbon?');
      expect((ai.pending! as KapyCloudConsent).recording, isFalse);
      await ai.proceed();
      expect(answers(), hasLength(1));
      await ai.ask('What did we decide?', recording: _link);
      expect(ai.pending, isNull);
      expect(answers(), hasLength(2));
    });

    test('another model writes the answer again, after the first', () async {
      final ai = await build(notes: notes());
      await ai.ask('What did we decide?', recording: _link);
      await ai.answerWith(FakeDeviceModel.apple);
      final messages = ai.current!.messages;
      expect(
        [for (final message in messages) message.role],
        [KapyRole.user, KapyRole.assistant, KapyRole.assistant],
      );
      expect(messages.last.model, FakeDeviceModel.apple);
      expect(device.asked, hasLength(2));
      expect(device.asked.last.notes.single.id, 'standup');
    });

    test(
      'reads the whole of a transcript that fits, with no mark to say so',
      () async {
        final ai = await build(notes: notes());
        await ai.ask('What did we decide?', recording: _link);
        final whole = ai.current!.messages.last;
        expect(whole.readTo, isNull);
        expect(ai.readWhole(ai.current!, whole), isTrue);
      },
    );

    test(
      'reads part of one that does not fit, whether it says so or not',
      () async {
        final long = await build(notes: notes(voice: _voice(minutes: 90)));
        await long.ask('What did we decide?', recording: _link);
        final part = long.current!.messages.last;
        expect(part.readTo, isNotNull);
        expect(long.readWhole(long.current!, part), isFalse);
        // As a build from before recording chats sends it again: no mark.
        final unmarked = KapyMessage(
          id: 'unmarked',
          role: KapyRole.assistant,
          text: part.text,
          at: part.at,
          model: part.model,
        );
        expect(long.readWhole(long.current!, unmarked), isFalse);
      },
    );

    test('suggests two questions, and one about a named speaker', () {
      const two = ['What did we decide?', 'What are the next steps?'];
      VoiceTranscript said(Map<int, String> speakers, {int people = 2}) =>
          VoiceTranscript(
            lang: 'en',
            engine: 'test',
            at: 0,
            segments: [
              for (var i = 0; i < 4; i++)
                TranscriptSegment(
                  s: i * 1000,
                  e: i * 1000 + 500,
                  t: 'Line $i',
                  speaker: i % people,
                ),
            ],
            speakers: speakers,
          );
      expect(recordingQuestions(null), two);
      expect(recordingQuestions(_voice().transcript), [
        ...two,
        'What did Arjun ask for?',
      ]);
      expect(recordingQuestions(said({})), two);
      expect(recordingQuestions(said({0: 'Sanjay'})), [
        ...two,
        'What did Sanjay ask for?',
      ]);
      expect(recordingQuestions(said({0: 'Sanjay'}, people: 1)), two);
    });
  });
}

/// A [NoteMediaReader] that hands back one picture and one left-out line
/// for the first note, and records whether pictures were asked for.
class _NoNative implements MediaNative {
  const _NoNative();

  @override
  Future<List<Uint8List>> videoFrames(
    String path,
    List<double> fractions,
    int maxSide,
  ) async => const [];

  @override
  Future<bool> videoAudio(String path, String outPath) async => false;

  @override
  Future<String?> pdfText(String path, int maxChars) async => null;
}

class _Media implements NoteMediaReader {
  _Media(this.jpeg);

  final Uint8List jpeg;
  final pictures = <bool>[];

  @override
  Future<void> warm() async {}

  @override
  void forget() {}

  @override
  String wordsFor(Note note) => '';

  @override
  Future<void> forgetWords(Iterable<String> hashes) async {}

  @override
  Future<GatheredMedia> gather({
    required List<ReadNote> notes,
    required NotesStore store,
    required RetrievalBudget budget,
    required bool pictures,
    Set<String> wordsOnly = const {},
    List<KapyAttachment> attached = const [],
    DateTime? attachedAt,
    AnswerHandles? handles,
  }) async {
    this.pictures.add(pictures);
    final first = notes.first;
    return GatheredMedia(
      notes: [
        ReadNote(
          id: first.id,
          title: first.title,
          text: '${first.text}\n\n[File "plan.txt"]\nFerry',
          edited: first.edited,
        ),
        ...notes.skip(1),
      ],
      images: [
        if (pictures)
          AnswerImage(note: 0, kind: KapyMediaKind.picture, jpeg: jpeg),
      ],
      leftOut: const [
        'Left out 1 video. Kapy AI looks at up to 2 in one answer.',
      ],
      read: {if (pictures) first.id: const KapyMediaRead(pictures: 1)},
    );
  }
}

class _HiddenHost implements KapyHost {
  @override
  bool hiddenOpen = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A device whose model is known only once it has been looked at, as the
/// real one's is.
class _ReadyOnRefresh extends FakeDeviceModel {
  _ReadyOnRefresh()
    : super(const DeviceModelState(status: DeviceModelStatus.unavailable));

  int refreshes = 0;

  @override
  Future<void> refresh() async {
    refreshes++;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    state = const DeviceModelState(
      status: DeviceModelStatus.ready,
      model: FakeDeviceModel.gemma,
    );
  }
}
