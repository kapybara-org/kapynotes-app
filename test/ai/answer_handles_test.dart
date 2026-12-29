import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/kapy_attachment.dart';
import 'package:kapy_notes/ai/lookups.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';

import 'ai_fakes.dart';

const _p = NoteAttachmentRef.placeholder;
final _key = Uint8List(32);

NoteImageRef _picture(int offset, String hash) => NoteImageRef(
  offset: offset,
  hash: hash,
  key: _key,
  mime: 'image/png',
  width: 10,
  height: 10,
  bytes: 1,
);

NoteFileRef _file(int offset, String hash, String name) => NoteFileRef(
  offset: offset,
  hash: hash,
  key: _key,
  mime: 'application/pdf',
  bytes: 1,
  name: name,
);

NoteVideoRef _video(int offset, String hash) => NoteVideoRef(
  offset: offset,
  hash: hash,
  key: _key,
  mime: 'video/mp4',
  bytes: 1,
  width: 10,
  height: 10,
  durationMs: 1000,
);

NoteVoiceRef _voice(int offset, String hash) => NoteVoiceRef(
  offset: offset,
  hash: hash,
  key: _key,
  bytes: 1,
  durationMs: 1000,
);

/// A note of [lines], each placeholder in them anchoring the next of [refs].
Note _note(
  String id,
  List<String> lines,
  List<NoteAttachmentRef Function(int offset)> refs, {
  NoteDrawing? drawing,
}) {
  final body = lines.join('\n');
  final offsets = [
    for (var i = 0; i < body.length; i++)
      if (body.codeUnitAt(i) == 0xFFFC) i,
  ];
  return Note(
    id: id,
    body: body,
    attachments: [for (final (i, ref) in refs.indexed) ref(offsets[i])],
    drawing: drawing,
    createdAt: testNow,
    updatedAt: testNow,
  );
}

class _NoNative implements MediaNative {
  const _NoNative();

  @override
  Future<List<Uint8List>> videoFrames(String p, List<double> f, int s) async =>
      const [];

  @override
  Future<bool> videoAudio(String path, String outPath) async => false;

  @override
  Future<String?> pdfText(String path, int maxChars) async => null;
}

void main() {
  final trip = _note(
    'note-7f3a',
    ['Lisbon trip', _p, 'Receipt $_p from the hotel', 'total = 40', '$_p$_p'],
    [
      (at) => _picture(at, 'aa11'),
      (at) => _file(at, 'bb22', 'lease "v2".pdf'),
      (at) => _video(at, 'cc33'),
      (at) => _voice(at, 'dd44'),
    ],
  );

  group('handles', () {
    test('each picture, drawing, video, recording and file gets its own, '
        'the same each time, and is known by it', () {
      final handles = AnswerHandles();
      const picture = AnswerMedia.inNote(
        AnswerMediaKind.picture,
        noteId: 'a',
        hash: 'h1',
      );
      expect(handles.handleOf(picture), 'm1');
      expect(handles.handleOf(const AnswerMedia.drawingOf('a')), 'm2');
      expect(
        handles.handleOf(
          const AnswerMedia.attached(AnswerMediaKind.file, hash: 'h9'),
        ),
        'm3',
      );
      expect(
        handles.handleOf(
          const AnswerMedia.inNote(
            AnswerMediaKind.picture,
            noteId: 'a',
            hash: 'h1',
          ),
        ),
        'm1',
      );
      expect(handles.mediaOf('m1')!.kept, 'media/a/h1');
      expect(handles.mediaOf('m2')!.kept, 'drawing/a');
      expect(handles.mediaOf('m3')!.kept, 'file/h9');
      expect(handles.mediaOf('m4'), isNull);
    });

    test('marks read as the server tells the model they do', () {
      final handles = AnswerHandles();
      expect(
        handles.mark(
          const AnswerMedia.inNote(
            AnswerMediaKind.recording,
            noteId: 'a',
            hash: 'h',
          ),
        ),
        '[Recording m1]',
      );
      expect(
        handles.mark(
          const AnswerMedia.attached(
            AnswerMediaKind.video,
            hash: 'v',
            name: 'sangeet "final".mov',
          ),
          more: ", what's said",
        ),
        "[Video m2 \"sangeet 'final'.mov\", what's said]",
      );
    });

    test('kept handles read back, and nothing else does', () {
      expect(AnswerKept.parse('note/n-1')!.link, isTrue);
      expect(AnswerKept.parse('note/n-1')!.noteId, 'n-1');
      expect(AnswerKept.parse('media/n-1/ab')!.media, 'media/n-1/ab');
      expect(AnswerKept.parse('drawing/n-1')!.drawing, isTrue);
      expect(AnswerKept.parse('file/ab')!.attached, isTrue);
      for (final other in [
        'm3',
        'n2',
        'note/a/b',
        'media/a',
        'file/a/b',
        'https://x.test/a',
        'note/../a',
        'note/a b',
      ]) {
        expect(AnswerKept.parse(other), isNull, reason: other);
      }
    });
  });

  group("marks in a note's text", () {
    test('each sits where its picture, file, video or recording does, '
        "and the calculator's results stay", () {
      final handles = AnswerHandles();
      final text = trip.readText({3: '40'});
      expect(
        handles.marked(trip, text, most: 12000),
        [
          'Lisbon trip',
          '[Picture m1]',
          'Receipt [File m2 "lease \'v2\'.pdf"] from the hotel',
          'total = 40 → 40',
          '[Video m3] [Recording m4]',
        ].join('\n'),
      );
      expect(handles.mediaOf('m1')!.kept, 'media/note-7f3a/aa11');
      expect(handles.mediaOf('m2')!.kept, 'media/note-7f3a/bb22');
      expect(handles.mediaOf('m3')!.kind, AnswerMediaKind.video);
      expect(handles.mediaOf('m4')!.kind, AnswerMediaKind.recording);
    });

    test("a drawing's mark comes first", () {
      final sketch = _note(
        'd1',
        ['Garden plan', 'beds by the wall'],
        const [],
        drawing: NoteDrawing([
          DrawElement(
            id: 'l',
            kind: DrawKind.line,
            points: [0, 0, 20, 10],
            z: 0,
          ),
        ]),
      );
      final handles = AnswerHandles();
      expect(
        handles.marked(sketch, sketch.searchText, most: 12000),
        '[Drawing m1]\nGarden plan\nbeds by the wall',
      );
      expect(handles.mediaOf('m1')!.kept, 'drawing/d1');
    });

    test('a note read in part is marked as far as it goes', () {
      final handles = AnswerHandles();
      final text = trip.searchText;
      final cut = text.substring(0, text.indexOf('from') + 2);
      expect(
        handles.marked(trip, cut, most: 12000),
        'Lisbon trip\n[Picture m1]\nReceipt  fr',
      );
      expect(handles.mediaOf('m3'), isNull);
    });

    test('never past what fits, and never half a mark', () {
      final handles = AnswerHandles();
      final text = trip.searchText;
      final marked = handles.marked(trip, text, most: 22);
      expect(marked, 'Lisbon trip\n');
      expect(marked.length, lessThanOrEqualTo(22));
      expect(handles.marked(trip, text, most: 24), 'Lisbon trip\n[Picture m1]');
    });

    test("text that isn't what the note reads goes as it was", () {
      final handles = AnswerHandles();
      const together = 'Mon 3 · Lisbon trip\nReceipt from the hotel';
      expect(handles.marked(trip, together, most: 12000), together);
      expect(handles.marked(trip, '', most: 12000), '');
    });
  });

  group('as the answer is kept', () {
    test('a picture by its handle, and a link by its ref, keep what they '
        'stand for on this device', () {
      final handles = AnswerHandles()..marked(trip, trip.searchText, most: 9);
      handles.marked(trip, trip.searchText, most: 12000);
      final ref = handles.refOf('note-7f3a');
      expect(ref, 'n1');
      expect(
        handles.kept(
          'Here it is:\n\n![the hotel receipt](kapy:m1)\n\n'
          'From [Lisbon trip](kapy:n1).',
        ),
        'Here it is:\n\n![the hotel receipt](kapy:media/note-7f3a/aa11)\n\n'
        'From [Lisbon trip](kapy:note/note-7f3a).',
      );
    });

    test('a handle or ref this question never gave is its words', () {
      final handles = AnswerHandles()
        ..marked(trip, trip.searchText, most: 12000)
        ..refOf('note-7f3a');
      expect(
        handles.kept(
          '![a guess](kapy:m9)\n'
          '![kept already](kapy:media/note-7f3a/aa11)\n'
          '[Other](kapy:n7) and [the lease](kapy:m2) and '
          '![a ref](kapy:n1) and [](kapy:n1)',
        ),
        'a guess\nkept already\nOther and the lease and a ref and ',
      );
    });

    test('a handle only mentioned in passing goes', () {
      final handles = AnswerHandles()
        ..marked(trip, trip.searchText, most: 12000)
        ..refOf('note-7f3a');
      expect(
        handles.kept(
          'The receipt (m1) is in Lisbon trip (n1), see kapy:m2 and '
          '[Picture m1] too. A flat of 50 (m9).',
        ),
        'The receipt is in Lisbon trip, see  and too. A flat of 50 (m9).',
      );
    });

    test('a web picture is left to the parser, which shows its words', () {
      final handles = AnswerHandles();
      const answer = '![logo](https://x.test/a.png)';
      expect(handles.kept(answer), answer);
    });
  });

  test('a picture or video whose smaller copy is still being made is not '
      'offered as media', () {
    expect(AnswerMediaKind.ofNote(_picture(0, 'shrinking-a')), isNull);
    expect(AnswerMediaKind.ofNote(_video(0, 'shrinking-b')), isNull);
    expect(AnswerMediaKind.ofNote(_video(0, 'b')), AnswerMediaKind.video);
    expect(AnswerMediaKind.ofNote(_voice(0, 'c')), AnswerMediaKind.recording);
  });

  group('refs', () {
    test('without lookups, n1, n2 in the order they are asked for', () {
      final handles = AnswerHandles();
      expect(handles.refOf('b'), 'n1');
      expect(handles.refOf('a'), 'n2');
      expect(handles.refOf('b'), 'n1');
      expect(handles.noteOf('n2'), 'a');
      expect(handles.noteOf('n3'), isNull);
    });

    test("with lookups, theirs, so a ref is the same in every round", () async {
      final notes = await notesWith([
        noteJson('lease', 'Rent agreement\nThe lease runs to August.'),
      ]);
      final lookups = KapyLookups(
        library: McpLibrary(notes: notes, engine: () => CalcEngine()),
        chats: () => const [],
        now: () => testNow,
        engine: () => CalcEngine(),
      );
      final handles = AnswerHandles()..lookups = lookups;
      expect(handles.refOf('trip'), 'n1');
      expect(lookups.refOf('trip'), 'n1');
      expect(lookups.refOf('lease'), 'n2');
      expect(handles.noteOf('n2'), 'lease');
      expect(
        handles.kept('See [the lease](kapy:n2).'),
        'See [the lease](kapy:note/lease).',
      );
    });
  });

  group('the chat so far, as it goes to a model', () {
    const earlier =
        'Here:\n\n![the receipt](kapy:media/note-7f3a/aa11)\n\n'
        '![the clip](kapy:media/note-7f3a/cc33)\n'
        '![](kapy:drawing/note-7f3a)\n'
        '![the lease](kapy:file/ee55)\n'
        'From [Lisbon trip](kapy:note/note-7f3a) and '
        '[Budget](kapy:note/budget-1).';

    AnswerMediaKind? kindOf(String noteId, String hash) =>
        AnswerMediaKind.ofNote(
          trip.attachments.firstWhere((ref) => ref.hash == hash),
        );

    test("media sent again is this question's handle, a note sent again "
        'its ref, and the rest their words', () {
      final handles = AnswerHandles()
        ..marked(trip, trip.searchText, most: 12000);
      final told = AnswerHandles.forModel(
        earlier,
        handles: handles,
        notes: {'note-7f3a'},
        kindOf: kindOf,
      );
      expect(
        told,
        'Here:\n\n![the receipt](kapy:m1)\n\n'
        '![the clip](kapy:m3)\n'
        '[drawing]\n'
        '[file: the lease]\n'
        'From [Lisbon trip](kapy:n1) and Budget.',
      );
    });

    test('media not sent again is its words, by what it is', () {
      final told = AnswerHandles.forModel(
        earlier,
        handles: AnswerHandles(),
        kindOf: kindOf,
      );
      expect(
        told,
        'Here:\n\n[picture: the receipt]\n\n'
        '[video: the clip]\n'
        '[drawing]\n'
        '[file: the lease]\n'
        'From Lisbon trip and Budget.',
      );
    });

    test("a note's id never leaves, nor a file's hash: not without handles, "
        'not cut short, not standing alone', () {
      const tricky =
          '$earlier\nSee kapy:note/note-7f3a or kapy:media/note-7f3a/aa11, '
          '[x](kapy:media/note-7f3a/aa11 and [y](kapy:note/note-7f3a';
      for (final handles in [null, AnswerHandles()]) {
        final told = AnswerHandles.forModel(
          tricky,
          handles: handles,
          notes: {'note-7f3a'},
        );
        expect(told, isNot(contains('note-7f3a')));
        expect(told, isNot(contains('budget-1')));
        expect(told, isNot(contains('aa11')));
        expect(told, isNot(contains('ee55')));
      }
      expect(
        AnswerHandles.forModel(tricky, notes: {'note-7f3a'}),
        allOf(contains('[picture: the receipt]'), contains('Lisbon trip')),
      );
    });

    test("a question's own handles from before mean nothing now", () {
      expect(
        AnswerHandles.forModel(
          '![old](kapy:m1) and [old note](kapy:n1)',
          handles: AnswerHandles()..marked(trip, trip.searchText, most: 99),
        ),
        '[picture: old] and old note',
      );
    });
  });

  test("copied or put in a note, an answer's pictures and links are their "
      'words', () {
    expect(
      AnswerHandles.words(
        'Here:\n\n![the receipt](kapy:media/note-7f3a/aa11)\n\n'
        'From [Lisbon trip](kapy:note/note-7f3a), kapy:note/note-7f3a, and '
        '[the web](https://x.test).',
      ),
      'Here:\n\nthe receipt\n\nFrom Lisbon trip, , and '
      '[the web](https://x.test).',
    );
  });

  group('the notes a question gathers', () {
    late Directory temp;
    late BlobStore blobs;
    late BlobStore attached;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('answer-handles-');
      blobs = BlobStore(directory: Directory('${temp.path}/blobs'));
      attached = BlobStore(directory: Directory('${temp.path}/attached'));
    });

    tearDown(() => temp.delete(recursive: true));

    test("the question's files come first, then each note's own, and "
        'without handles nothing is marked', () async {
      final reader = NoteMediaReader(
        blobs: blobs,
        native: const _NoNative(),
        cache: () async => Directory('${temp.path}/cache'),
        attachments: attached,
      );
      final lease = KapyAttachment(
        kind: KapyAttachmentKind.file,
        hash: await attached.put(
          Uint8List.fromList('Rent is due on the 5th.'.codeUnits),
          extension: '.txt',
        ),
        name: 'Lease.txt',
        mime: 'text/plain',
        bytes: 23,
      );
      final store = await notesWith([trip.toJson()]);
      Future<GatheredMedia> gather(AnswerHandles? handles) => reader.gather(
        notes: [
          ReadNote(
            id: trip.id,
            title: trip.title,
            text: trip.searchText,
            edited: trip.updatedAt,
          ),
        ],
        store: store,
        budget: RetrievalBudget.cloud,
        pictures: false,
        attached: [lease],
        attachedAt: testNow,
        handles: handles,
      );

      final handles = AnswerHandles();
      final media = await gather(handles);
      expect(
        media.notes.first.text,
        '[File m1 "Lease.txt"]\nRent is due on the 5th.',
      );
      expect(
        media.notes.last.text,
        startsWith(
          'Lisbon trip\n[Picture m2]\n'
          'Receipt [File m3 "lease _v2_.pdf"] from the hotel\n'
          'total = 40\n[Video m4] [Recording m5]',
        ),
      );
      expect(handles.mediaOf('m1')!.kept, 'file/${lease.hash}');

      final plain = await gather(null);
      expect(plain.notes.first.text, startsWith('[File "Lease.txt"]'));
      expect(plain.notes.last.text, startsWith('Lisbon trip\nReceipt  from'));
    });
  });
}
