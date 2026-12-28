import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/ai/kapy_actions.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/mcp/mcp_settings.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';

class _Host implements KapyHost {
  final calls = <String>[];

  @override
  bool hiddenOpen = false;

  @override
  void openNote(String id) => calls.add('note:$id');

  @override
  void openDay(DateTime day) => calls.add('day:${day.month}-${day.day}');

  @override
  void openRecap(String kind, DateTime day) => calls.add('recap:$kind');

  @override
  void openSettings(String place, String? row) => calls.add('settings:$row');

  @override
  Future<void> take(KapyStep step) async =>
      calls.add('take:${step.kind.name}:${step.id}');

  @override
  Future<bool> timeTask(String noteId, String words, TaskTime time) async =>
      false;

  @override
  Future<List<String>> accountFacts() async {
    calls.add('account');
    return const ['Plan: Pro', 'Signed-in devices: Studio Mac (macos)'];
  }

  @override
  Future<bool> dayTask(String noteId, String words, DateTime day) async =>
      false;
}

void main() {
  late MemoryStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;
  late FakeDeviceModel device;
  late _Host host;
  late List<http.Request> sent;
  late Map<String, Object?> act;

  setUp(() async {
    store = MemoryStore();
    notes = await notesWith([
      noteJson('kyoto', 'Kyoto in April\nSuica card'),
      noteJson('pricing', 'Pricing\nPro is 4 a month'),
      noteJson('diary', 'Secret diary\nKyoto plans with Sam', hidden: true),
    ], store: store);
    prefs = LayoutPrefs(store);
    device = FakeDeviceModel();
    host = _Host();
    sent = [];
    act = {'reply': 'Done.', 'changes': [], 'newNote': null};
  });

  Map<String, Object?> body(String path) =>
      jsonDecode(
            sent.lastWhere((request) => request.url.path.endsWith(path)).body,
          )
          as Map<String, Object?>;

  List<Map<String, Object?>> sentNotes(String path) => [
    for (final note in body(path)['notes']! as List)
      note as Map<String, Object?>,
  ];

  Future<KapyAiController> build({
    bool cloud = true,
    NoteMediaReader? media,
  }) async {
    final ai = KapyAiController(
      media: media,
      store: store,
      notes: notes,
      device: device,
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client: MockClient((request) async {
        sent.add(request);
        final usage = {
          'used': 3,
          'limit': 500,
          'remaining': 497,
          'resetsAt': testNow.add(const Duration(days: 9)).toIso8601String(),
        };
        if (request.url.path.endsWith('/ai/act')) {
          return http.Response(
            jsonEncode({...act, 'sources': [], 'usage': usage, 'credits': 1}),
            200,
          );
        }
        final pictures = (jsonDecode(request.body) as Map).containsKey(
          'images',
        );
        return http.Response(
          jsonEncode({
            'answer': 'cloud answer',
            'usage': usage,
            if (pictures) 'credits': 2,
          }),
          200,
        );
      }),
      secrets: InMemorySecureStore(),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
      environment: const {},
      library: McpLibrary(
        notes: notes,
        engine: CalcEngine.new,
        settings: McpSettings(prefs: prefs),
      ),
    );
    ai.host = host;
    addTearDown(ai.dispose);
    if (!cloud) ai.defaultModel = FakeDeviceModel.apple;
    return ai;
  }

  Future<void> ask(
    KapyAiController ai,
    String question, {
    String? onScreen,
  }) async {
    await ai.ask(question, onScreen: onScreen);
    if (ai.pending is KapyCloudConsent) await ai.proceed();
  }

  KapyMessage answerOf(KapyAiController ai) => ai.current!.messages.last;

  group('answers about the person’s own data', () {
    test('a question about counts and the account reads what the app knows, '
        'as one more note', () async {
      final ai = await build();
      await ask(
        ai,
        'How many notes did I write in November, and which plan '
        'am I on?',
      );
      final facts = sentNotes('/ai/answer').last;
      expect(facts['title'], 'Your Kapy Notes');
      expect(facts['text'], contains('November 2026: 2'));
      expect(facts['text'], contains('- Plan: Pro'));
      expect(host.calls, ['account']);
      expect(answerOf(ai).text, 'cloud answer');
      expect(
        answerOf(ai).read.map((ref) => ref.noteId),
        isNot(contains('')),
        reason: 'the facts are no note of the person’s',
      );
    });

    test('only what the question needs goes: none for a question about a '
        'note’s words, none with a note picked, and none for one about the '
        'open note', () async {
      final ai = await build();
      await ask(ai, 'What did I write about Kyoto?');
      expect(
        sentNotes('/ai/answer').map((note) => note['title']),
        isNot(contains('Your Kapy Notes')),
      );
      await ai.ask(
        'How many notes do I have?',
        mentions: const [
          KapyMention(kind: KapyMentionKind.note, id: 'kyoto', label: 'Kyoto'),
        ],
      );
      expect(
        sentNotes('/ai/answer').map((note) => note['title']),
        isNot(contains('Your Kapy Notes')),
      );
      await ask(ai, 'How many tasks are in this note?', onScreen: 'kyoto');
      expect(sentNotes('/ai/answer').map((note) => note['title']), [
        'Kyoto in April',
      ]);
      expect(host.calls, isEmpty);
    });

    test('with a note open, a question about all notes still gets what the '
        'app knows of them', () async {
      final ai = await build();
      await ask(ai, 'How many notes do I have?', onScreen: 'kyoto');
      expect(
        sentNotes('/ai/answer').map((note) => note['title']),
        contains('Your Kapy Notes'),
      );
    });

    test('Hidden Notes are read only while open; locked, nothing says they '
        'exist', () async {
      final ai = await build();
      await ask(ai, 'What are my Kyoto plans? How many notes do I have?');
      final locked = jsonEncode(sentNotes('/ai/answer'));
      expect(locked, isNot(contains('Secret diary')));
      expect(locked, isNot(contains('Hidden')));
      expect(locked, contains('- Notes: 2 '));

      host.hiddenOpen = true;
      await ask(ai, 'What are my Kyoto plans? How many notes do I have?');
      final open = jsonEncode(sentNotes('/ai/answer'));
      expect(open, contains('Kyoto plans with Sam'));
      expect(open, contains('In Hidden Notes, which is open now: 1'));
    });
  });

  group('with nothing tagged, all the notes', () {
    test('"what am i upto?" reads the last week’s notes and gets the days '
        'and open tasks, and Hidden Notes stays out', () async {
      store = MemoryStore();
      notes = await notesWith([
        noteJson('kyoto', 'Kyoto in April\nSuica card\n☐ Book the ryokan'),
        noteJson('pricing', 'Pricing\nPro is 4 a month'),
        noteJson(
          'march',
          'Lisbon\nTram 28',
          updated: testNow.subtract(const Duration(days: 40)),
        ),
        noteJson('diary', 'Secret diary\nKyoto plans with Sam', hidden: true),
      ], store: store);
      final ai = await build();
      await ask(ai, 'what am i upto?');
      final sent = sentNotes('/ai/answer');
      expect(sent.map((note) => note['title']), [
        'Kyoto in April',
        'Pricing',
        'Your Kapy Notes',
      ]);
      final facts = sent.last['text']! as String;
      expect(facts, contains('2026-11-17 (Tuesday):'));
      expect(facts, contains('2026-11-11 (Wednesday):'));
      expect(facts, contains('Tasks: 1 open, 0 done. Open ones:'));
      expect(facts, contains('Book the ryokan'));
      expect(jsonEncode(sent), isNot(contains('Secret diary')));
      expect(answerOf(ai).leftOut, isEmpty);
      expect(answerOf(ai).latest, 2);
      expect(answerOf(ai).read.map((ref) => ref.noteId), ['kyoto', 'pricing']);
    });

    test(
      'a question whose words no note holds reads the recent notes, the '
      'last week\'s days and the open tasks, and the answer says so',
      () async {
        final ai = await build();
        await ask(ai, 'What did the dentist say?');
        final sent = sentNotes('/ai/answer');
        expect(sent.map((note) => note['title']), [
          'Kyoto in April',
          'Pricing',
          'Your Kapy Notes',
        ]);
        expect(sent.last['text'], contains('2026-11-11 (Wednesday):'));
        expect(jsonEncode(sent), isNot(contains('Secret diary')));
        expect(answerOf(ai).latest, 2);
        expect(answerOf(ai).leftOut, [
          'No note mentions “dentist”, so Kapy AI read your latest notes. Type '
              '@ to pick others.',
        ]);
      },
    );

    testWidgets('a latest note goes as its words alone, so its picture stays '
        'on the device and the answer is 1 credit, while a note that '
        'matches still sends its picture', (tester) async {
      await tester.runAsync(() async {
        final temp = await Directory.systemTemp.createTemp('kapy-latest-');
        addTearDown(() => temp.delete(recursive: true));
        final blobs = BlobStore(directory: Directory('${temp.path}/blobs'));
        final picture = NoteImageRef(
          offset: 11,
          hash: await blobs.put(
            img.encodePng(img.Image(width: 64, height: 32)),
            extension: 'png',
          ),
          key: Uint8List(32),
          mime: 'image/png',
          width: 64,
          height: 32,
          bytes: 1,
        );
        store = MemoryStore();
        store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
        notes = await notesWith([
          Note(
            id: 'board',
            body: 'Whiteboard\n${NoteAttachmentRef.placeholder}',
            attachments: [picture],
            createdAt: testNow,
            updatedAt: testNow,
          ).toJson(),
          noteJson('pricing', 'Pricing\nPro is 4 a month'),
        ], store: store);
        final ai = await build(
          media: NoteMediaReader(
            blobs: blobs,
            native: const PlatformMediaNative(),
            cache: () async => Directory('${temp.path}/cache'),
          ),
        );

        await ask(ai, 'what am i upto?');
        expect(sentNotes('/ai/answer').map((note) => note['title']), [
          'Whiteboard',
          'Pricing',
          'Your Kapy Notes',
        ]);
        expect(body('/ai/answer').containsKey('images'), isFalse);
        expect(answerOf(ai).latest, 2);
        expect(answerOf(ai).read.every((ref) => ref.media == null), isTrue);
        expect(answerOf(ai).credits, isNull);

        await ask(ai, 'What does the whiteboard show?');
        expect(sentNotes('/ai/answer').map((note) => note['title']), [
          'Whiteboard',
        ]);
        expect(body('/ai/answer')['images'], hasLength(1));
        expect(answerOf(ai).latest, 0);
        expect(answerOf(ai).credits, 2);
        expect(
          answerOf(ai).read.single.media,
          const KapyMediaRead(pictures: 1),
        );
      });
    });

    test('the recent notes a weak match reads leave room for the days and '
        'open tasks they bring', () async {
      store = MemoryStore();
      notes = await notesWith([
        for (var i = 0; i < 6; i++)
          noteJson(
            'week$i',
            'Week note $i\n'
                '${'☐ Call the venue about the long list of chairs $i\n' * 30}'
                '${'Plans for the week ahead. ' * 400}',
            updated: testNow.subtract(Duration(days: i)),
          ),
      ], store: store);
      final ai = await build();
      await ask(ai, 'What did the dentist say?');
      final sent = sentNotes('/ai/answer');
      final facts = sent.singleWhere(
        (note) => note['title'] == 'Your Kapy Notes',
      );
      expect(facts['text'], contains('2026-11-17 (Tuesday):'));
      final read = [
        for (final note in sent)
          if (note != facts) (note['text']! as String).length,
      ];
      expect(
        read.fold(0, (sum, chars) => sum + chars),
        lessThanOrEqualTo(
          RetrievalBudget.cloud.chars - (facts['text']! as String).length,
        ),
      );
    });

    test('on this device, the same notes go, within its room', () async {
      final ai = await build(cloud: false);
      await ask(ai, 'what am i upto?');
      expect(device.asked.last.notes.map((note) => note.title), [
        'Kyoto in April',
        'Pricing',
        'Your Kapy Notes',
      ]);
    });
  });

  group('acting', () {
    test('Kapy AI Cloud is offered the actions, takes the ones it chose, and '
        'one Undo takes back everything', () async {
      act['actions'] = [
        {'do': 'pin_note', 'input': '{"note": "Pricing"}'},
        {
          'do': 'set_setting',
          'input': '{"setting": "light_or_dark", "value": "Dark"}',
        },
        {'do': 'open_note', 'input': '{"note": "Kyoto in April"}'},
      ];
      final ai = await build();
      await ask(ai, 'Pin my Pricing note, switch to dark mode and open Kyoto');
      final offered = [
        for (final spec in body('/ai/act')['actions']! as List)
          (spec as Map)['name'],
      ];
      expect(offered, containsAll(['pin_note', 'set_setting', 'delete_note']));
      final answer = answerOf(ai);
      expect(answer.act!.status, KapyActStatus.applied);
      expect(answer.act!.done, [
        'Pinned “Pricing”',
        'Set “Light or dark” to Dark',
        'Opened “Kyoto in April”',
      ]);
      expect(notes.pinnedNoteIds, contains('pricing'));
      expect(prefs.appearance, AppearanceMode.dark);
      expect(host.calls, ['note:kyoto']);

      expect(ai.canUndo(answer), isTrue);
      ai.undo(answer);
      expect(notes.pinnedNoteIds, isNot(contains('pricing')));
      expect(prefs.appearance, isNot(AppearanceMode.dark));
      expect(answerOf(ai).act!.status, KapyActStatus.undone);
    });

    test('a delete is only made ready, and the person’s tap takes it through '
        'the app', () async {
      act['actions'] = [
        {'do': 'delete_note', 'input': '{"note": "Pricing"}'},
      ];
      final ai = await build();
      await ask(ai, 'Delete my Pricing note');
      final answer = answerOf(ai);
      expect(notes.byId('pricing')!.isTrashed, isFalse);
      expect(answer.act!.steps.single.label, 'Delete “Pricing”');
      expect(host.calls, isEmpty);

      ai.takeStep(answer.act!.steps.single);
      await Future<void>.delayed(Duration.zero);
      expect(host.calls, ['take:deleteNote:pricing']);
    });

    test('a step on a note hidden since does nothing while Hidden Notes is '
        'locked', () async {
      act['actions'] = [
        {'do': 'delete_note', 'input': '{"note": "Pricing"}'},
      ];
      final ai = await build();
      await ask(ai, 'Delete my Pricing note');
      final step = answerOf(ai).act!.steps.single;
      notes.hide('pricing');

      ai.takeStep(step);
      await Future<void>.delayed(Duration.zero);
      expect(host.calls, isEmpty);

      host.hiddenOpen = true;
      ai.takeStep(step);
      await Future<void>.delayed(Duration.zero);
      expect(host.calls, ['take:deleteNote:pricing']);
    });

    test('with a note picked, actions reach only that note', () async {
      act['actions'] = [
        {'do': 'pin_note', 'input': '{"note": "Pricing"}'},
      ];
      final ai = await build();
      await ai.ask(
        'Pin Pricing',
        onScreen: 'kyoto',
        mentions: const [
          KapyMention(kind: KapyMentionKind.note, id: 'kyoto', label: 'Kyoto'),
        ],
      );
      if (ai.pending is KapyCloudConsent) await ai.proceed();
      expect(notes.pinnedNoteIds, isNot(contains('pricing')));
      expect(
        answerOf(ai).act!.refused.single,
        contains('only act on the notes you attached'),
      );
    });

    test(
      'the device’s model is offered no actions and says so plainly',
      () async {
        device.reply = jsonEncode({
          'reply': 'Done.',
          'changes': [],
          'newNote': null,
          'actions': [
            {'do': 'pin_note', 'input': '{"note": "Pricing"}'},
          ],
        });
        final ai = await build(cloud: false);
        await ask(ai, 'Pin my Pricing note');
        expect(device.asked.last.act!.actions, isEmpty);
        expect(notes.pinnedNoteIds, isNot(contains('pricing')));
        expect(
          answerOf(ai).leftOut,
          contains(
            'Kapy AI on this device can add to notes and answer questions. To '
            'change settings or organise notes, pick Kapy AI Cloud.',
          ),
        );
      },
    );
  });

  group('a question about a stretch of days', () {
    // testNow is Tuesday 17 Nov 2026, 12:00.
    DateTime ago(int days) => testNow.subtract(Duration(days: days));

    test('reads all of that time’s notes, listing each one it read, and the '
        'open note only when the question is about it', () async {
      store = MemoryStore();
      notes = await notesWith([
        noteJson('open', 'Recipe\nDal makhani', updated: ago(60)),
        for (var i = 0; i < 20; i++)
          noteJson('n$i', 'Daily log\nEvent $i', updated: ago(i)),
        noteJson('old', 'Daily log\nLong ago', updated: ago(90)),
        noteJson('diary', 'Secret diary\nDay 3', updated: ago(3), hidden: true),
      ], store: store);
      final ai = await build();
      await ask(ai, 'What did I write this month?', onScreen: 'open');
      final body = jsonEncode(sentNotes('/ai/answer'));
      for (var i = 0; i < 17; i++) {
        expect(body, contains('Event $i'), reason: 'day $i of November');
      }
      expect(body, isNot(contains('Event 17')), reason: 'October');
      expect(body, isNot(contains('Dal makhani')));
      expect(body, isNot(contains('Secret diary')));
      expect(sentNotes('/ai/answer').length, lessThanOrEqualTo(12));
      final answer = answerOf(ai);
      expect(answer.read.map((ref) => ref.noteId).toSet(), {
        for (var i = 0; i < 17; i++) 'n$i',
      });
      expect(answer.leftOut, isEmpty);
    });

    test('more than one answer reads: the answer says how many it read in '
        'full, and the rest go by title', () async {
      store = MemoryStore();
      notes = await notesWith([
        for (var i = 0; i < 60; i++)
          noteJson('n$i', 'Note $i\n${'word ' * 300}', updated: ago(i * 5)),
      ], store: store);
      final ai = await build();
      await ask(ai, 'What were the big things this year?');
      final sent = sentNotes('/ai/answer');
      expect(
        sent.fold<int>(
          0,
          (sum, note) => sum + (note['text']! as String).length,
        ),
        lessThanOrEqualTo(48000),
      );
      expect(
        sent.map((note) => note['title']),
        contains('Your notes from this year'),
      );
      final answer = answerOf(ai);
      final read = answer.read.length;
      expect(read, lessThan(60));
      expect(
        answer.leftOut.first,
        'There are 60 notes from this year, more '
        'than Kapy AI reads at once. It read $read in full and the rest by '
        'title.',
      );
      expect(body('/ai/answer')['leftOut'], contains(answer.leftOut.first));
    });

    test('Try again asks beside the same open note', () async {
      final ai = await build();
      await ask(ai, 'summarise this', onScreen: 'kyoto');
      final first = sentNotes('/ai/answer').map((n) => n['title']).toList();
      await ai.tryAgain();
      expect(sentNotes('/ai/answer').map((n) => n['title']), first);
      expect(first, ['Kyoto in April']);
    });
  });
}
