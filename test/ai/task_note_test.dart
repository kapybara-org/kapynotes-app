import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/ask_dates.dart';
import 'package:kapy_notes/ai/kapy_actions.dart';
import 'package:kapy_notes/ai/kapy_attachment.dart';
import 'package:kapy_notes/ai/note_actions.dart';
import 'package:kapy_notes/ai/task_note.dart';
import 'package:kapy_notes/ai/task_note_media.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_change.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/video/video_ingest.dart';

import '../mcp/mcp_test_helpers.dart';

const _fixtures = 'test/fixtures/kapy_ai_note';

void main() {
  // Wednesday 23 December 2026, 14:30.
  final now = DateTime(2026, 12, 23, 14, 30);
  const ask = 'Remind me to call this client on 7th Dec';
  late Directory temp;
  late BlobStore blobs;
  late McpFixture f;
  late KapyAttachmentStore kept;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('task-note');
    addTearDown(() => temp.delete(recursive: true));
    blobs = BlobStore(directory: Directory('${temp.path}/blobs'));
    kept = KapyAttachmentStore(
      blobs: BlobStore(directory: Directory('${temp.path}/ai-attachments')),
      videoMetadata: (_) async =>
          const VideoMetadata(width: 160, height: 120, durationMs: 1000),
    );
    f = McpFixture(blobs: blobs);
  });

  Future<List<KapyAttachment>> attach(List<String> names) async {
    final batch = await kept.addFiles([
      for (final name in names) XFile(name),
    ], maxBytes: 25 * 1024 * 1024);
    expect(batch.refused, isNull);
    return batch.attached;
  }

  Future<List<NoteAttachmentRef>> media(List<String> names) async =>
      noteMediaOf(await attach(names), from: kept.blobs, to: blobs);

  Map<String, Object?> card({Object? when = const _Default()}) => {
    'title': 'Rahul Sharma, Acme Corp',
    'task': 'Call Rahul Sharma',
    'when': when is _Default
        ? {'words': 'on 7th Dec', 'date': '2026-12-07', 'time': null}
        : when,
    'details': [
      {'label': 'Name', 'value': 'Rahul Sharma'},
      {'label': 'Company', 'value': 'Acme Corp, Sales Manager'},
      {'label': 'Phone', 'value': '+91 98200 12345'},
      {'label': 'Email', 'value': 'rahul.sharma@acme.example'},
      {'label': 'Address', 'value': '12 MG Road, Pune 411001'},
    ],
  };

  Future<TaskNoteMade> make(
    Map<String, Object?> input, {
    String question = ask,
    List<NoteAttachmentRef> attached = const [],
    List<String> files = const [],
    bool markdownNote = false,
  }) => makeTaskNote(
    f.library,
    input,
    question: question,
    now: now,
    media: attached,
    markdownNote: markdownNote,
    files: files,
  );

  group('the note', () {
    test('holds the title, the media, the task right under it, then the '
        'details', () async {
      final photo = await media(['$_fixtures/card.jpg']);
      final made = await make(card(), attached: photo);
      final note = f.notes.byId(made.note.id)!;
      expect(
        note.body,
        'Rahul Sharma, Acme Corp\n'
        '${NoteAttachmentRef.placeholder}\n'
        '☐ Call Rahul Sharma · 7 Dec 2027\n'
        'Name: Rahul Sharma\n'
        'Company: Acme Corp, Sales Manager\n'
        'Phone: +91 98200 12345\n'
        'Email: rahul.sharma@acme.example\n'
        'Address: 12 MG Road, Pune 411001',
      );
      expect(note.attachments, hasLength(1));
      final ref = note.attachments.single;
      expect(ref, isA<NoteImageRef>());
      expect(note.body[ref.offset], NoteAttachmentRef.placeholder);
      expect(made.task!.when, AskWhen(DateTime(2027, 12, 7), nextYear: true));
      expect(f.library.tasksIn(note).single.text, made.task!.text);
    });

    test('takes every kind, in the order attached', () async {
      final files = await media([
        '$_fixtures/card.jpg',
        '$_fixtures/chat.png',
        'test/fixtures/tone_5s.m4a',
        '$_fixtures/invoice.pdf',
        '$_fixtures/clip.mp4',
        '$_fixtures/memo.mp3',
      ]);
      final made = await make(card(), attached: files);
      final note = f.notes.byId(made.note.id)!;
      expect(note.attachments.map((ref) => ref.runtimeType), [
        NoteImageRef,
        NoteImageRef,
        NoteVoiceRef,
        NoteFileRef,
        NoteVideoRef,
        NoteFileRef,
      ]);
      final lines = note.body.split('\n');
      expect(lines.sublist(1, 7), everyElement(NoteAttachmentRef.placeholder));
      expect(lines[7], startsWith('☐ Call Rahul Sharma'));
      for (final ref in note.attachments) {
        expect(note.body[ref.offset], NoteAttachmentRef.placeholder);
        expect(await blobs.has(ref.hash), isTrue);
      }
      final voice = note.attachments.whereType<NoteVoiceRef>().single;
      expect(voice.durationMs, inInclusiveRange(4900, 5100));
      expect(note.attachments.whereType<NoteFileRef>().map((ref) => ref.name), [
        'invoice.pdf',
        'memo.mp3',
      ]);
    });

    test('with nothing attached has the task and details only', () async {
      final made = await make(card());
      expect(
        f.notes.byId(made.note.id)!.body,
        startsWith(
          'Rahul Sharma, Acme Corp\n☐ Call Rahul Sharma · 7 Dec 2027\nName:',
        ),
      );
    });

    test('uses Markdown’s box when notes are written in Markdown', () async {
      final made = await make(card(), markdownNote: true);
      expect(
        f.notes.byId(made.note.id)!.body.split('\n')[1],
        '- [ ] Call Rahul Sharma · 7 Dec 2027',
      );
    });

    test('is one Undo, and Recently deleted takes it', () async {
      final made = await make(
        card(),
        attached: await media(['$_fixtures/card.jpg']),
      );
      expect(made.undo.possible(), isTrue);
      made.undo.run();
      expect(f.notes.byId(made.note.id)!.isTrashed, isTrue);
    });

    test('can’t be undone once the person has changed it', () async {
      final made = await make(card());
      final id = made.note.id;
      f.notes.updateDocument(id, '${f.notes.byId(id)!.body}\nmine', const []);
      expect(made.undo.possible(), isFalse);
    });

    test('is refused past the Free note limit', () async {
      f = McpFixture(blobs: blobs, canCreate: false);
      await expectLater(
        make(card()),
        throwsA(
          isA<McpRefusal>().having(
            (r) => r.message,
            'message',
            contains('note limit'),
          ),
        ),
      );
    });

    test('is refused when an attached file has gone from the device', () async {
      final photo = await media(['$_fixtures/card.jpg']);
      await blobs.delete(photo.single.hash);
      await expectLater(
        make(card(), attached: photo),
        throwsA(isA<McpRefusal>()),
      );
    });

    test('can’t take a file asked about on another device', () async {
      final files = await attach(['$_fixtures/invoice.pdf']);
      await kept.blobs.delete(files.single.hash);
      await expectLater(
        noteMediaOf(files, from: kept.blobs, to: blobs),
        throwsA(
          isA<McpRefusal>().having(
            (r) => r.message,
            'message',
            contains('“invoice.pdf” isn’t on this device'),
          ),
        ),
      );
    });

    test('keeps a picture’s preview with it', () async {
      final photo = (await attach(['$_fixtures/card.jpg'])).single;
      final refs = await noteMediaOf([photo], from: kept.blobs, to: blobs);
      final ref = refs.single as NoteImageRef;
      expect(ref.hash, photo.hash);
      expect(await blobs.has(ref.hash), isTrue);
      if (ref.thumbHash case final thumb?) {
        expect(await blobs.has(thumb), isTrue);
      }
    });

    test('takes its title from the task when the model gave none', () async {
      final made = await make({...card(), 'title': '  '});
      expect(made.note.title, 'Call Rahul Sharma');
    });
  });

  group('the task', () {
    test('only when the person’s own words ask for one', () async {
      final made = await make(
        card(),
        question: 'Save this business card as a note',
      );
      expect(made.task, isNull);
      expect(f.library.tasksIn(f.notes.byId(made.note.id)!), isEmpty);
    });

    test('in Hindi and Hinglish asks too', () async {
      for (final question in [
        'is client ko 7 Dec ko call karna yaad dila dena',
        'इस क्लाइंट को 7 दिसंबर को कॉल करना याद दिलाना',
      ]) {
        expect(asksForTask(question), isTrue, reason: question);
      }
    });

    test('drops a box the model wrote in front of its words', () async {
      final made = await make({...card(), 'task': '- [ ] Call Rahul Sharma'});
      expect(made.task!.text, 'Call Rahul Sharma · 7 Dec 2027');
    });

    test('has no date when the date’s words aren’t the person’s', () async {
      final made = await make(
        card(when: {'words': '1 Jan', 'date': '2027-01-01', 'time': '09:00'}),
        question: 'Remind me to call this client',
      );
      expect(made.task!.text, 'Call Rahul Sharma');
      expect(made.task!.when, isNull);
      expect(made.task!.dateDropped, isFalse);
    });

    test('takes its date by the app’s rules, not the model’s', () async {
      final made = await make(
        card(
          when: {
            'words': 'tomorrow at 5',
            'date': '2027-06-01',
            'time': '05:00',
          },
        ),
        question: 'Remind me to call him tomorrow at 5',
      );
      expect(made.task!.when, AskWhen(DateTime(2026, 12, 24), minute: 17 * 60));
      expect(made.task!.text, 'Call Rahul Sharma · 24 Dec 2026, 17:00');
    });

    test('says so when the date had passed', () async {
      final made = await make(
        card(when: {'words': '7 Dec 2025', 'date': '2025-12-07'}),
        question: 'Remind me to call him on 7 Dec 2025',
      );
      expect(made.task!.when, isNull);
      expect(made.task!.dateDropped, isTrue);
      expect(made.task!.text, 'Call Rahul Sharma');
    });

    test('round-trips, and a record without one reads', () {
      final task = KapyTaskMade(
        text: 'Call Rahul Sharma · 7 Dec 2027, 9:00',
        when: AskWhen(DateTime(2027, 12, 7), minute: 540, nextYear: true),
      );
      final json = jsonDecode(jsonEncode(task.toJson()));
      expect(KapyTaskMade.fromJson(json), task);
      expect(
        KapyTaskMade.fromJson({'text': 'Call'}),
        const KapyTaskMade(text: 'Call'),
      );
      expect(KapyTaskMade.fromJson({'when': 3}), isNull);
    });
  });

  group('the details', () {
    test('keep only phones and emails that read as them, at most 12', () async {
      final made = await make({
        ...card(),
        'details': [
          {'label': 'Phone', 'value': 'call the front desk'},
          {'label': 'Email', 'value': 'not an email'},
          {'label': 'Mobile', 'value': '98111 22233'},
          {'label': 'Note', 'value': 'line one\nline two'},
          {'label': 'Blank', 'value': '  '},
          for (var i = 0; i < 20; i++) {'label': 'Item $i', 'value': 'v$i'},
        ],
      });
      final lines = f.notes
          .byId(made.note.id)!
          .body
          .split('\n')
          .skip(2)
          .toList();
      expect(lines.first, 'Mobile: 98111 22233');
      expect(lines[1], 'Note: line one line two');
      expect(lines, hasLength(taskNoteDetailsMax));
      expect(lines.join('\n'), isNot(contains('front desk')));
      expect(lines.join('\n'), isNot(contains('not an email')));
    });

    test('keep a detail whose label only has a phone or email word inside '
        'another word', () async {
      final made = await make({
        ...card(),
        'details': [
          {'label': 'Hotel', 'value': 'Taj Mahal Palace'},
          {'label': 'Invoice number', 'value': 'INV-2041'},
          {'label': 'Cancellation', 'value': 'Free until 5 Dec'},
          {'label': 'Voicemail', 'value': '98111 22233'},
          {'label': 'Telephone', 'value': 'ask at reception'},
          {'label': 'E-mail', 'value': 'rahul at work'},
        ],
      });
      final lines = f.notes
          .byId(made.note.id)!
          .body
          .split('\n')
          .skip(2)
          .toList();
      expect(lines, [
        'Hotel: Taj Mahal Palace',
        'Invoice number: INV-2041',
        'Cancellation: Free until 5 Dec',
        'Voicemail: 98111 22233',
      ]);
    });

    test('never carry an attachment’s mark or a control character', () async {
      final made = await make({
        ...card(),
        'details': [
          {
            'label': 'Name',
            'value': 'Rahul${NoteAttachmentRef.placeholder}\u0007 Sharma',
          },
        ],
      });
      final note = f.notes.byId(made.note.id)!;
      expect(note.body, endsWith('Name: Rahul Sharma'));
      expect(note.attachments, isEmpty);
    });

    test('never name a file the note already holds', () async {
      final made = await make(
        {
          ...card(),
          'details': [
            {'label': 'File', 'value': 'leak.mp4'},
            {'label': 'Place', 'value': 'Flat 4B'},
          ],
        },
        files: const ['leak.mp4'],
      );
      expect(
        f.notes.byId(made.note.id)!.body,
        endsWith(
          '☐ Call Rahul Sharma'
          ' · 7 Dec 2027\nPlace: Flat 4B',
        ),
      );
    });
  });

  group('a new note the model wrote', () {
    test('goes under the files, its styles kept and its links only the '
        'person’s', () async {
      final photo = await media(['$_fixtures/chat.png']);
      final made = await make(
        {
          'title': 'Chat with Vikram',
          'task': null,
          'body':
              '\n**Dinner** at Olive Bistro\n- [ ] Book a cab\n'
              '[menu](https://evil.example/menu)',
        },
        question: 'Make a note of this chat',
        attached: photo,
      );
      expect(made.task, isNull);
      final note = f.notes.byId(made.note.id)!;
      expect(
        note.body,
        'Chat with Vikram\n${NoteAttachmentRef.placeholder}\n'
        'Dinner at Olive Bistro\n\n• Book a cab\nmenu',
      );
      final bold = note.formats.single;
      expect(bold.format, NoteFormat.bold);
      expect(note.body.substring(bold.start, bold.end), 'Dinner');
    });

    test('lists what the files ask for instead of making tasks of it, unless '
        'the person asks', () async {
      final input = {
        'title': 'Chat with Vikram',
        'body': '- [ ] Send Rs 5,000\n☐ Pay the deposit',
      };
      final listed = await make(input, question: 'Make a note of this chat');
      expect(
        f.notes.byId(listed.note.id)!.body,
        'Chat with Vikram\n• Send Rs 5,000\n• Pay the deposit',
      );
      final tasks = await make(
        input,
        question: 'Make a note of this chat with its tasks',
      );
      expect(
        f.notes.byId(tasks.note.id)!.body,
        'Chat with Vikram\n☐ Send Rs 5,000\n☐ Pay the deposit',
      );
    });

    test('leaves a box in code as it was written', () async {
      final listed = await make({
        'title': 'Setup',
        'body': '☐ Pay the deposit\n```\n- [ ] keep this box\n```',
      }, question: 'Make a note of this');
      final body = f.notes.byId(listed.note.id)!.body;
      expect(body, contains('- [ ] keep this box'));
      expect(body, isNot(contains('☐ Pay the deposit')));
    });

    test('follows the task and details when there are some', () async {
      final made = await make({...card(), 'body': '*Met at the expo*'});
      final note = f.notes.byId(made.note.id)!;
      expect(
        note.body,
        endsWith(
          'Address: 12 MG Road, Pune 411001\n'
          'Met at the expo',
        ),
      );
      final italic = note.formats.single;
      expect(note.body.substring(italic.start, italic.end), 'Met at the expo');
    });

    test('is refused when it is too long', () async {
      await expectLater(
        make({
          'title': 'Long',
          'body': 'x' * (ActLimits.newNote + 1),
        }, question: 'Make a note of this'),
        throwsA(isA<McpRefusal>()),
      );
    });

    group('from a reply with files attached', () {
      const reply = ActReply(
        reply: 'Made a note of the chat.',
        newNote: (title: 'Chat with Vikram', body: 'Dinner at Olive Bistro'),
      );

      test('is made as the note with the files on top', () {
        final turned = withFilesOnTop(
          reply,
          question: 'Make a note of this chat',
          targetId: null,
        );
        expect(turned.newNote, isNull);
        expect(turned.reply, reply.reply);
        expect(turned.actions.single.name, taskNoteAction);
        expect(turned.actions.single.input, {
          'title': 'Chat with Vikram',
          'task': null,
          'body': 'Dinner at Olive Bistro',
        });
      });

      test('is left alone when the files’ note is made already, or when it '
          'would wait to be asked', () {
        final both = ActReply(
          reply: reply.reply,
          newNote: reply.newNote,
          actions: const [
            (name: taskNoteAction, input: {'title': 'Vikram'}),
          ],
        );
        expect(
          withFilesOnTop(both, question: 'Make a note', targetId: null),
          same(both),
        );
        expect(
          withFilesOnTop(reply, question: 'What is this?', targetId: null),
          same(reply),
        );
        expect(
          withFilesOnTop(
            reply,
            question: 'Add this to the list',
            targetId: 'open',
          ),
          same(reply),
        );
      });
    });
  });

  group('with task times', () {
    late NotesStore notes;
    late TaskLibrary tasksLibrary;
    late TasksController tasks;
    late McpLibrary library;
    var clock = DateTime(2026, 12, 23, 14, 30);

    setUp(() async {
      clock = DateTime(2026, 12, 23, 14, 30);
      DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));
      final store = McpTestStore();
      notes = NotesStore(store, blobs: blobs);
      tasksLibrary = TaskLibrary(
        notes: notes,
        store: store,
        storage: MemoryDocStorage(),
        now: tick,
      );
      await notes.load();
      await tasksLibrary.load();
      tasks = TasksController(
        notes: notes,
        library: tasksLibrary,
        canEdit: (_) => true,
        now: tick,
      );
      library = McpLibrary(
        notes: notes,
        engine: () => f.engine,
        canCreate: () => true,
      );
      addTearDown(() {
        tasks.dispose();
        tasksLibrary.dispose();
      });
    });

    Future<TaskNoteMade> timed(
      Map<String, Object?> input, {
      String question = ask,
    }) => makeTaskNote(
      library,
      input,
      question: question,
      now: now,
      media: const [],
      markdownNote: false,
      timeTask: tasks.timeTaskIn,
      dayTask: tasks.dayTaskIn,
    );

    TaskEntry entryIn(String noteId) =>
        tasks.read().open.singleWhere((item) => item.note.id == noteId).entry;

    test('a day alone gets 9:00 with Remind me on, and the words keep no '
        'date', () async {
      final made = await timed(card());
      expect(
        notes.byId(made.note.id)!.body.split('\n')[1],
        '☐ Call Rahul Sharma',
      );
      expect(
        entryIn(made.note.id).time.v,
        TaskTime(DateTime(2027, 12, 7), 540, alert: true),
      );
      expect(made.task!.reminds, isTrue);
      expect(
        made.task!.when,
        AskWhen(DateTime(2027, 12, 7), minute: 540, nextYear: true),
      );
      expect(entryIn(made.note.id).repeat.v, isNull);
    });

    test('a day alone, with no reminder asked for, puts the task on that day '
        'with no hour (KAP-1034)', () async {
      final made = await timed(
        card(),
        question: 'Add a to-do to call this client on 7th Dec',
      );
      final entry = entryIn(made.note.id);
      expect(entry.time.v, isNull, reason: 'no hour nobody asked for');
      expect(entry.onDay, DateTime(2027, 12, 7));
      expect(
        notes.byId(made.note.id)!.body.split('\n')[1],
        '☐ Call Rahul Sharma',
      );
      expect(made.task!.onDay, isTrue);
      expect(made.task!.reminds, isFalse);
      expect(made.task!.text, 'Call Rahul Sharma');
      expect(
        KapyAiChange.taskLabel(made.task!),
        'Call Rahul Sharma · ${made.task!.when!.label}',
      );
      expect(
        KapyAiChange.taskLines(made.task!),
        everyElement(isNot(contains('couldn’t'))),
      );
      final record = made.task!.toJson();
      expect(record['onDay'], isTrue);
      expect(KapyTaskMade.fromJson(record), made.task);
      expect(
        TaskEntry.fromPayload('x', entry.toPayload())!.onDay,
        DateTime(2027, 12, 7),
      );
    });

    test('a day alone with a reminder asked for, in Hinglish too, gets 9:00 '
        'with Remind me on', () async {
      for (final question in [
        'Set a reminder to call this client on 7th Dec',
        'Call this client on 7th Dec, yaad dila dena',
      ]) {
        final made = await timed(card(), question: question);
        expect(
          entryIn(made.note.id).time.v,
          TaskTime(DateTime(2027, 12, 7), 540, alert: true),
          reason: question,
        );
        expect(made.task!.onDay, isFalse, reason: question);
      }
    });

    test('a task that can’t be put on its day says so', () async {
      final made = await makeTaskNote(
        library,
        card(),
        question: 'Add a to-do to call this client on 7th Dec',
        now: now,
        media: const [],
        markdownNote: false,
        timeTask: tasks.timeTaskIn,
        dayTask: (_, _, _) async => false,
      );
      expect(made.task!.onDay, isFalse);
      expect(made.task!.reminds, isFalse);
      expect(
        KapyAiChange.taskLines(made.task!),
        contains(
          'Kapy AI couldn’t put the task on ${made.task!.when!.label}. Open '
          'the task to set its day.',
        ),
      );
    });

    test('only words that ask to be reminded ask for a reminder', () {
      for (final question in [
        'Remind me to buy milk on Friday',
        'Set a reminder for Friday',
        'ping me on Friday about the milk',
        'Friday ko milk yaad dila dena',
        'शुक्रवार को दूध लाना याद दिला देना',
      ]) {
        expect(asksToBeReminded(question), isTrue, reason: question);
      }
      for (final question in [
        'Add milk for Friday',
        'Add a task to remember the milk on Friday',
        'Make a to-do for the unreminded bills on Friday',
      ]) {
        expect(asksToBeReminded(question), isFalse, reason: question);
      }
    });

    test('today with no time is the next whole hour once 9:00 has gone, '
        'never a time already past', () async {
      final made = await timed(
        card(when: {'words': 'today', 'date': null, 'time': null}),
        question: 'Remind me to call him today',
      );
      expect(
        entryIn(made.note.id).time.v,
        TaskTime(DateTime(2026, 12, 23), 15 * 60, alert: true),
      );
      expect(made.task!.when!.minute, 15 * 60);
      expect(
        taskNoteMinute(DateTime(2026, 12, 23), DateTime(2026, 12, 23, 8, 59)),
        540,
      );
      expect(
        taskNoteMinute(DateTime(2026, 12, 23), DateTime(2026, 12, 23, 9)),
        600,
      );
      expect(
        taskNoteMinute(DateTime(2026, 12, 23), DateTime(2026, 12, 23, 23, 10)),
        23 * 60 + 59,
      );
      expect(
        taskNoteMinute(DateTime(2026, 12, 24), DateTime(2026, 12, 23, 23, 10)),
        540,
      );
    });

    test('a time said is the task’s time', () async {
      final made = await timed(
        card(when: {'words': 'tomorrow at 5', 'date': null, 'time': null}),
        question: 'Remind me to call him tomorrow at 5',
      );
      expect(
        entryIn(made.note.id).time.v,
        TaskTime(DateTime(2026, 12, 24), 17 * 60, alert: true),
      );
    });

    test('the time goes with the record a sync sends', () async {
      final made = await timed(card());
      final payload = entryIn(made.note.id).toPayload();
      expect(
        TaskEntry.fromPayload('x', payload)!.time.v,
        TaskTime(DateTime(2027, 12, 7), 540, alert: true),
      );
    });

    test('a task without a date gets no time', () async {
      final made = await timed(
        card(when: null),
        question: 'Remind me to call him',
      );
      expect(entryIn(made.note.id).time.v, isNull);
      expect(made.task!.reminds, isFalse);
    });

    test('Undo takes the task off the list with its note', () async {
      final made = await timed(card());
      made.undo.run();
      await tasks.reconcileNow();
      expect(
        tasks.read().open.where((item) => item.note.id == made.note.id),
        isEmpty,
      );
    });

    test('a time said for today that has already gone claims no reminder '
        'that will never ring', () async {
      for (final (words, question) in [
        ('today at 9', 'Remind me to call him today at 9'),
        ('today at 9am', 'Remind me to call him today at 9am'),
      ]) {
        final made = await timed(
          card(when: {'words': words, 'date': null, 'time': null}),
          question: question,
        );
        final time = entryIn(made.note.id).time.v;
        final rings =
            time != null &&
            time.alert &&
            DateTime(
              time.day.year,
              time.day.month,
              time.day.day,
            ).add(Duration(minutes: time.minute)).isAfter(now);
        expect(made.task!.reminds, rings, reason: question);
      }
    });

    test('a time said that has gone sets no reminder, keeps the date in the '
        'words and says so', () async {
      final made = await timed(
        card(when: {'words': 'today at 9am', 'date': null, 'time': null}),
        question: 'Remind me to call him today at 9am',
      );
      expect(entryIn(made.note.id).time.v, isNull);
      expect(made.task!.reminds, isFalse);
      expect(made.task!.timePassed, isTrue);
      expect(made.task!.text, 'Call Rahul Sharma · 23 Dec 2026, 9:00');
      final evening = await timed(
        card(when: {'words': 'today at 9', 'date': null, 'time': null}),
        question: 'Remind me to call him today at 9',
      );
      expect(
        entryIn(evening.note.id).time.v,
        TaskTime(DateTime(2026, 12, 23), 21 * 60, alert: true),
      );
      expect(evening.task!.timePassed, isFalse);
      final record = made.task!.toJson();
      expect(record['timePassed'], isTrue);
      expect(KapyTaskMade.fromJson(record), made.task);
    });

    test('a task that can’t be found keeps no time, and says so', () async {
      final made = await makeTaskNote(
        library,
        card(),
        question: ask,
        now: now,
        media: const [],
        markdownNote: false,
        timeTask: (_, _, _) async => false,
      );
      expect(made.task!.reminds, isFalse);
      expect(made.task!.text, 'Call Rahul Sharma');
    });
  });

  group('taking it as an action', () {
    Future<KapyActionsDone> take(
      List<KapyAction> actions, {
      KapyAsked? asked,
      String question = ask,
    }) => takeKapyActions(
      actions,
      library: f.library,
      offered: {for (final spec in kapyActionSpecs()) spec.name},
      asked:
          asked ??
          (
            question: question,
            now: now,
            markdownNote: false,
            files: const ['card.jpg'],
            media: () => media(['$_fixtures/card.jpg']),
            timeTask: null,
            dayTask: null,
            talk: false,
          ),
    );

    test('is offered with what it takes', () {
      final spec = kapyActionSpecs().singleWhere(
        (spec) => spec.name == taskNoteAction,
      );
      expect(spec.about, contains('"details"'));
      expect(spec.about.length, lessThan(4000));
      final all = kapyActionSpecs(settings: f.settings);
      expect(
        all.fold(0, (sum, spec) => sum + spec.about.length),
        lessThan(16000),
      );
    });

    test('makes the note, with one Undo for it and the rest', () async {
      final done = await take([
        (name: taskNoteAction, input: card()),
        (name: 'pin_note', input: {'note': 'Rahul Sharma, Acme Corp'}),
      ]);
      final made = done.made!;
      expect(made.task!.text, 'Call Rahul Sharma · 7 Dec 2027');
      expect(f.notes.byId(made.note.id)!.attachments, hasLength(1));
      expect(done.done, hasLength(1));
      expect(f.notes.pinnedNoteIds, contains(made.note.id));
      done.undo!.run();
      expect(f.notes.byId(made.note.id)!.isTrashed, isTrue);
    });

    test('makes one such note an answer', () async {
      final done = await take([
        (name: taskNoteAction, input: card()),
        (name: taskNoteAction, input: card()),
      ]);
      expect(done.made, isNotNull);
      expect(done.refused, ['Kapy AI makes one note like this at a time.']);
    });

    test('makes nothing where it isn’t asked for here', () async {
      final done = await takeKapyActions(
        [(name: taskNoteAction, input: card())],
        library: f.library,
        offered: {taskNoteAction},
      );
      expect(done.made, isNull);
      expect(done.refused, hasLength(1));
    });
  });
}

class _Default {
  const _Default();
}
