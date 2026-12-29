import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';
import 'package:kapy_notes/meetings/meeting_language.dart';
import 'package:kapy_notes/meetings/meeting_notes.dart';
import 'package:kapy_notes/meetings/meeting_outline.dart';
import 'package:kapy_notes/meetings/meeting_words.dart';
import 'package:kapy_notes/speech/transcriber.dart';

import '../calendar/calendar_fakes.dart';
import '../recaps/recap_fixtures.dart';

/// Words for each track's file, by its name: what the computer's speech
/// model would write down.
class _Words implements Transcriber {
  _Words(this.byTrack);

  final Map<String, List<TranscriptSegment>> byTrack;
  TranscriberReadiness ready = TranscriberReadiness.ready;
  Object? fail;
  final List<String> heard = [];

  /// Runs while each track is written down: time passing, say.
  void Function()? during;

  /// What each track waits for before its words come.
  Future<void>? hold;

  /// Runs each time it's asked whether it's ready.
  void Function()? asked;

  /// Never answers, as a speech service that stopped would.
  bool never = false;

  @override
  Future<TranscriberReadiness> readiness() async {
    asked?.call();
    return ready;
  }

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) async {
    final name = audio.uri.pathSegments.last;
    heard.add(name);
    if (never) return Completer<TranscriptDraft>().future;
    during?.call();
    if (hold case final waiting?) await waiting;
    if (fail case final error?) throw error;
    return TranscriptDraft(
      engine: 'sherpa/parakeet-tdt-0.6b-v3-int8',
      lang: 'en',
      segments: byTrack[name] ?? const [],
    );
  }
}

/// The film's made-up call: the others' lines on the computer's sound, the
/// person's own on the microphone, and the two said between 0:20 and 0:28
/// off the record, which no track holds.
const _said = [
  ('call', 4500, 'Morning, can you hear me alright?'),
  ('room', 8850, 'Yes, loud and clear. Shall we start with the launch?'),
  ('call', 13180, 'The store pictures still show the old sidebar.'),
  ('room', 17350, 'Then let’s move the launch to the twenty-second.'),
  ('off', 21600, 'This part is off the record, the budget is tight.'),
  ('off', 25900, 'Nobody outside this call should hear that.'),
  ('call', 30110, 'Agreed. I’ll confirm with them on Monday.'),
  ('room', 34380, 'Great. I’ll send you the new screenshots today.'),
];

/// Two pieces, as the film's: 0:00.247 to 0:20.343, then 0:28.826 on.
final _pieces = [
  const MeetingPiece(
    Duration(milliseconds: 247),
    Duration(milliseconds: 20096),
  ),
  const MeetingPiece(
    Duration(milliseconds: 28826),
    Duration(milliseconds: 29760),
  ),
];

/// Where a moment in the meeting is in a track made of [_pieces].
int _trackTime(int meetingMs) {
  var before = 0;
  for (final piece in _pieces) {
    final at = piece.at.inMilliseconds;
    final length = piece.length.inMilliseconds;
    if (meetingMs >= at && meetingMs < at + length) {
      return before + meetingMs - at;
    }
    before += length;
  }
  throw StateError('$meetingMs was not recorded');
}

Map<String, List<TranscriptSegment>> _filmWords() => {
  for (final track in ['call', 'room'])
    '$track.m4a': [
      for (final (on, at, line) in _said)
        if (on == track)
          TranscriptSegment(
            s: _trackTime(at),
            e: _trackTime(at) + 3000,
            t: line,
          ),
    ],
};

Future<Directory> _finishedFolder(
  Directory root, {
  bool call = true,
  bool room = true,
  List<MeetingPiece>? pieces,
  String name = '20270108T101500-a9ee088e',
}) async {
  final dir = Directory('${root.path}/$name')..createSync(recursive: true);
  final list = [
    for (final piece in pieces ?? _pieces)
      [piece.at.inMilliseconds, piece.length.inMicroseconds],
  ];
  File('${dir.path}/meeting.json').writeAsStringSync(
    jsonEncode({
      'startedAt': DateTime(2027, 1, 8, 10, 15).toIso8601String(),
      'pieces': {'1': 247, '2': 28826},
      'finished': true,
      'tracks': [if (call) 'call.m4a', if (room) 'room.m4a'],
      'pieceList': {'call': call ? list : [], 'room': room ? list : []},
    }),
  );
  if (call) File('${dir.path}/call.m4a').writeAsBytesSync([0]);
  if (room) File('${dir.path}/room.m4a').writeAsBytesSync([0]);
  return dir;
}

String _outline({String summary = 'Launch moves to the 22nd.'}) => jsonEncode({
  'summary': summary,
  'decisions': [
    {'at': '0:17', 'text': 'Launch on the twenty-second'},
  ],
  'todos': [
    {
      'text': 'Confirm with the store',
      'who': 'The others',
      'due': '2027-01-11',
    },
    {'text': 'Send the new screenshots', 'who': 'You', 'due': '2027-01-08'},
  ],
  'timeline': [
    {'at': '0:04', 'text': 'Where the launch stands'},
  ],
});

/// Waits, a little at a time, for what files on disk make true.
Future<void> _until(bool Function() met) async {
  for (var i = 0; i < 200 && !met(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(met(), isTrue);
}

/// A store whose changes reach the disk only when it's flushed, as the
/// app's do on a timer.
/// [words], on a computer whose recognisers know only [speaks]: ready in
/// those and "Detect automatically", and in no other.
class _Speaks implements Transcriber {
  _Speaks(this.words, this.speaks, this.language, [this.heard]);

  final _Words words;
  final Set<String> speaks;
  final String? language;

  /// Each track written down, after the language it was held to.
  final List<String>? heard;

  @override
  Future<TranscriberReadiness> readiness() async =>
      language == null || speaks.contains(language)
      ? (speaks.isEmpty
            ? TranscriberReadiness.unsupported
            : TranscriberReadiness.ready)
      : TranscriberReadiness.unsupported;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) {
    heard?.add('${this.language}:${audio.uri.pathSegments.last}');
    return words.transcribe(audio: audio, requestId: requestId);
  }
}

class _HeldStore extends MemoryLocalStore {
  final Map<String, Object?> onDisk = {};

  @override
  Future<void> flush() async => onDisk.addAll(data);
}

/// A store whose writes reach the disk only once [hold] completes.
class _HangingStore extends MemoryLocalStore {
  final hold = Completer<void>();

  @override
  Future<void> flush() => hold.future;
}

void main() {
  late Directory root;
  late NotesStore notes;
  late MemoryLocalStore store;
  late _Words words;
  late ScriptedEngine engine;
  late DateTime now;
  ({AnswerEngine engine, KapyModel model})? ai;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('meeting_notes');
    notes = NotesStore(MemoryLocalStore());
    await notes.load();
    store = MemoryLocalStore();
    words = _Words(_filmWords());
    engine = ScriptedEngine()..reply = (_) => _outline();
    now = DateTime(2027, 1, 8, 11);
    ai = (engine: engine, model: KapyModel.cloud);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  MeetingNotes writer({
    bool disposedAfter = true,
    bool withFolders = false,
    LocalStore? on,
    String device = 'Sanjay’s MacBook Air',
    Duration? wordsTakeAtMost,
    MeetingLanguage? language,
    Transcriber Function()? transcriber,
    Duration? Function()? keepSound,
  }) {
    final made = MeetingNotes(
      store: on ?? store,
      notes: notes,
      transcriber: transcriber ?? () => words,
      language: language,
      keepSound: keepSound,
      ai: () => ai,
      device: () => device,
      folders: withFolders ? () async => root : null,
      wordsTakeAtMost: wordsTakeAtMost == null
          ? MeetingNotes.wordsTakeAtMostHere
          : (_) => wordsTakeAtMost,
      now: () => now,
    );
    made.placer = (ref, about, _) async {
      final note = notes.create(
        body: '${about.title}\n${NoteAttachmentRef.placeholder}\n',
        authored: false,
      );
      notes.updateDocument(note.id, note.body, const [], [
        ref.copyWith(offset: about.title.length + 1),
      ]);
      return note.id;
    };
    if (disposedAfter) addTearDown(made.dispose);
    return made;
  }

  final about = MeetingAbout(
    title: 'Weekly design sync',
    startedAt: DateTime(2027, 1, 8, 10, 15),
    people: const ['Arjun Mehta'],
  );

  NoteMeetingRef only() => notes.notes
      .expand((note) => note.attachments)
      .whereType<NoteMeetingRef>()
      .single;

  Future<void> record(MeetingNotes writer, {Directory? folder}) async {
    final tracks = await MeetingFolder(
      folder ?? await _finishedFolder(root),
    ).finish();
    await writer.add(tracks!, about);
  }

  test(
    'the film’s call: every word said on the record, nothing said off it',
    () async {
      final made = writer();
      await record(made);
      final ref = only();
      expect(ref.stage, MeetingNoteStage.done);
      expect(ref.durationMs, 28826 + 29760);
      expect(ref.gaps, [(20343, 8483)]);
      expect(ref.device, 'Sanjay’s MacBook Air');
      final written = ref.transcript!.segments;
      expect(
        [for (final s in written) (s.speaker, s.s, s.t)],
        [
          for (final (on, at, line) in _said)
            if (on != 'off')
              (on == 'room' ? meetingYou : meetingOthers, at, line),
        ],
      );
      final everything = jsonEncode(
        notes.notes.map((n) => n.toJson()).toList(),
      );
      for (final (on, _, line) in _said) {
        expect(everything.contains(line), on != 'off', reason: line);
      }
      expect(ref.outline!.summary, 'Launch moves to the 22nd.');
      expect(ref.outline!.todos, hasLength(2));
      expect(made.jobs, isEmpty);
      expect(words.heard, ['room.m4a', 'call.m4a']);
    },
  );

  test('a recording that stopped by itself after a long quiet: its note '
      'says so', () async {
    final folder = await _finishedFolder(root);
    await MeetingFolder(folder).noteStoppedQuiet();
    await record(writer(), folder: folder);
    expect(only().stoppedQuiet, isTrue);
  });

  test('an AI known only after a wait still writes the outline', () async {
    final known = ai;
    ai = null;
    final made = MeetingNotes(
      store: store,
      notes: notes,
      transcriber: () => words,
      ai: () async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return known;
      },
      device: () => 'Sanjay’s MacBook Air',
      now: () => now,
    );
    addTearDown(made.dispose);
    made.placer = writer().placer;
    await record(made);
    expect(only().stage, MeetingNoteStage.done);
    expect(only().outline!.summary, 'Launch moves to the 22nd.');
  });

  test('an outline that can\'t be read twice keeps the words, says so, and '
      'Try again writes it from the words, the sound gone', () async {
    engine.reply = (_) => 'Sure! Here is a summary of the meeting.';
    final made = writer(withFolders: true);
    final folder = await _finishedFolder(root);
    await record(made, folder: folder);
    expect(only().stage, MeetingNoteStage.done);
    expect(only().outline, isNull);
    expect(only().outlineMissed, isTrue);
    expect(only().transcript!.segments, hasLength(6));
    expect(made.jobs, isEmpty);

    await folder.delete(recursive: true);
    engine.reply = (_) => _outline();
    expect(await made.writeAgain(notes.notes.single.id, only()), isTrue);
    await _until(() => made.jobs.isEmpty);
    expect(only().outline!.summary, 'Launch moves to the 22nd.');
    expect(only().outlineMissed, isFalse);
  });

  test(
    'no AI: the words, the gaps and the sound, and nothing waiting',
    () async {
      ai = null;
      final made = writer();
      await record(made);
      final ref = only();
      expect(ref.stage, MeetingNoteStage.done);
      expect(ref.transcript!.segments, hasLength(6));
      expect(ref.outline, isNull);
      expect(made.jobs, isEmpty);
    },
  );

  test('no internet: the words now, the outline once it is back', () async {
    engine.script.add(const AnswerOffline());
    final made = writer();
    await record(made);
    expect(only().stage, MeetingNoteStage.outline);
    expect(only().transcript, isNotNull);
    expect(made.jobs.single.attempts, 1);
    expect(
      made.jobs.single.nextAt,
      now.add(MeetingNotes.firstWait).millisecondsSinceEpoch,
    );

    await made.drain();
    expect(engine.asked, hasLength(1), reason: 'not due yet');

    now = now.add(MeetingNotes.firstWait);
    await made.drain();
    expect(only().stage, MeetingNoteStage.done);
    expect(only().outline, isNotNull);
    expect(made.jobs, isEmpty);
  });

  test('a silent call is said to be one, with nothing to write up', () async {
    words = _Words(const {});
    final made = writer();
    await record(made);
    expect(only().stage, MeetingNoteStage.nothingSaid);
    expect(only().transcript, isNull);
    expect(engine.asked, isEmpty);
    expect(made.jobs, isEmpty);
  });

  test(
    'one voice only: a call heard on the microphone alone is all you',
    () async {
      final made = writer();
      await record(made, folder: await _finishedFolder(root, call: false));
      final ref = only();
      expect(ref.transcript!.segments.map((s) => s.speaker).toSet(), {
        meetingYou,
      });
      expect(words.heard, ['room.m4a']);
    },
  );

  test('no speech model yet: it waits with its sound, then writes', () async {
    words.ready = TranscriberReadiness.needsDownload;
    final made = writer();
    await record(made);
    expect(only().stage, MeetingNoteStage.needsSpeech);
    expect(made.jobs, hasLength(1));

    words.ready = TranscriberReadiness.ready;
    await made.drain();
    expect(only().stage, MeetingNoteStage.done);
    expect(made.jobs, isEmpty);
  });

  test('a computer that can write nothing down still keeps the sound '
      'waiting, with no language to blame', () async {
    words.ready = TranscriberReadiness.unsupported;
    final made = writer(
      language: MeetingLanguage(
        chosen: () => 'hi',
        transcriberIn: (language) => _Speaks(words, const {}, language),
        own: () => 'en',
      ),
    );
    await record(made);
    expect(only().stage, MeetingNoteStage.needsSpeech);
    expect(only().language, isNull);
    expect(made.jobs, hasLength(1));

    words.ready = TranscriberReadiness.ready;
    await made.drain();
    expect(only().stage, MeetingNoteStage.done);
    expect(made.jobs, isEmpty);
  });

  // KAP-1009: a meeting in a language its computer can't write down was
  // given up on, and choosing another language never brought its words.
  group('a language this computer can\'t write down', () {
    late String? chosen;
    late Set<String> speaks;
    late MeetingLanguage language;
    late List<String> heardIn;

    setUp(() {
      chosen = 'hi';
      speaks = {'en', 'de', 'fr'};
      heardIn = [];
      language = MeetingLanguage(
        chosen: () => chosen,
        transcriberIn: (code) => _Speaks(words, speaks, code, heardIn),
        own: () => 'de',
      );
    });

    MeetingNotes waiting({LocalStore? on}) => writer(
      on: on,
      language: language,
      transcriber: () => _Speaks(words, speaks, chosen, heardIn),
    );

    test('the note says which, its sound waits, and choosing one this '
        'computer has writes it down by itself, then its summary', () async {
      final made = waiting();
      await record(made);
      expect(only().stage, MeetingNoteStage.needsSpeech);
      expect(only().language, 'hi');
      expect(only().transcript, isNull);
      expect(made.jobs, hasLength(1));

      await made.drain();
      expect(made.jobs, hasLength(1), reason: 'never given up on');

      chosen = 'en';
      await made.drain();
      expect(only().stage, MeetingNoteStage.done);
      expect(only().language, isNull);
      expect(only().transcript!.segments, isNotEmpty);
      expect(only().outline!.summary, 'Launch moves to the 22nd.');
      expect(heardIn, ['en:room.m4a', 'en:call.m4a']);
      expect(made.jobs, isEmpty);
    });

    test('or it is written down in the language this computer has, with '
        'the setting left as it is', () async {
      final made = waiting();
      await record(made);
      final note = notes.notes.single.id;
      expect(await made.writeAgain(note, only(), language: 'de'), isTrue);
      await _until(() => only().stage == MeetingNoteStage.done);
      expect(heardIn, ['de:room.m4a', 'de:call.m4a']);
      expect(chosen, 'hi');
    });

    test('a quit doesn\'t lose it: the next launch still waits, and the '
        'language chosen meanwhile writes it down', () async {
      final disk = _HeldStore();
      final first = writer(
        on: disk,
        disposedAfter: false,
        language: language,
        transcriber: () => _Speaks(words, speaks, chosen),
      );
      await record(first);
      await disk.flush();
      first.dispose();
      chosen = 'fr';
      final next = waiting(on: disk);
      await next.drain();
      expect(only().stage, MeetingNoteStage.done);
    });

    test('one an earlier build gave up on is picked up again while its '
        'sound is here', () async {
      final made = writer(
        disposedAfter: false,
        withFolders: true,
        language: language,
        transcriber: () => _Speaks(words, speaks, chosen),
      );
      await record(made, folder: await _finishedFolder(root));
      expect(only().stage, MeetingNoteStage.needsSpeech);
      made.dispose();
      chosen = 'en';
      final again = writer(
        withFolders: true,
        language: language,
        transcriber: () => _Speaks(words, speaks, chosen),
        on: MemoryLocalStore(),
      );
      await again.placerReady();
      expect(only().stage, MeetingNoteStage.done);
    });

    test('a Mac whose recogniser has only English: any other language, its '
        'own included, is written down in English instead', () async {
      speaks = {'en'};
      expect(await language.gap(), (chosen: 'hi', instead: 'en'));
      chosen = 'de';
      expect(await language.gap(), (chosen: 'de', instead: 'en'));
      chosen = 'en';
      expect(await language.gap(), isNull);
      chosen = null;
      expect(await language.gap(), isNull);
    });

    test('a computer that has the chosen language has no gap', () async {
      chosen = 'fr';
      expect(await language.gap(), isNull);
    });

    test('a Mac with no recogniser at all writes nothing down, whatever the '
        'language, "Detect automatically" included', () async {
      speaks = {};
      expect(await language.gap(), isNull);
      expect(await language.writesNothing(), isTrue);
      chosen = null;
      expect(await language.writesNothing(), isTrue);

      speaks = {'en'};
      expect(await language.writesNothing(), isFalse);
      chosen = 'hi';
      expect(
        await language.writesNothing(),
        isFalse,
        reason: 'it writes down in English instead',
      );
    });

    test('the language it is to be written down in instead is kept across '
        'a quit', () async {
      final disk = _HeldStore();
      final first = writer(
        on: disk,
        disposedAfter: false,
        language: language,
        transcriber: () => _Speaks(words, speaks, chosen),
      );
      await record(first);
      speaks = {'en'};
      final note = notes.notes.single.id;
      expect(await first.writeAgain(note, only(), language: 'de'), isTrue);
      await first.drain();
      expect(first.jobs.single.language, 'de');
      await disk.flush();
      first.dispose();

      speaks = {'en', 'de'};
      final next = waiting(on: disk);
      await next.drain();
      expect(only().stage, MeetingNoteStage.done);
      expect(heardIn, ['de:room.m4a', 'de:call.m4a']);
      expect(chosen, 'hi');
    });

    // KAP-1009: a recording waits to be written down for as long as it
    // takes, but its sound goes as Settings › Meetings › Keep the sound
    // says, and the note says until when, then that it went.
    group('its sound, kept as the setting says', () {
      late Duration? keep;
      final started = DateTime(2027, 1, 8, 10, 15);

      setUp(() => keep = const Duration(days: 30));

      MeetingNotes kept() => writer(
        withFolders: true,
        language: language,
        transcriber: () => _Speaks(words, speaks, chosen, heardIn),
        keepSound: () => keep,
      );

      test('while it waits, the note says until when, and follows the '
          'setting', () async {
        final made = kept();
        await record(made, folder: await _finishedFolder(root));
        expect(only().stage, MeetingNoteStage.needsSpeech);
        expect(
          only().soundUntil,
          started.add(const Duration(days: 30)).millisecondsSinceEpoch,
        );

        keep = const Duration(days: 7);
        await made.drain();
        expect(
          only().soundUntil,
          started.add(const Duration(days: 7)).millisecondsSinceEpoch,
        );

        keep = null;
        await made.drain();
        expect(only().soundUntil, isNull, reason: 'kept always');
        expect(made.jobs, hasLength(1));
      });

      test('waiting for the speech model says it too', () async {
        words.ready = TranscriberReadiness.needsDownload;
        final made = writer(withFolders: true, keepSound: () => keep);
        await record(made, folder: await _finishedFolder(root));
        expect(only().stage, MeetingNoteStage.needsSpeech);
        expect(only().language, isNull);
        expect(
          only().soundUntil,
          started.add(const Duration(days: 30)).millisecondsSinceEpoch,
        );
      });

      test('the clean-up takes it on the setting\'s day; the job ends, and '
          'the note says the sound was deleted, offering nothing that would '
          'need it', () async {
        final made = kept();
        await record(made, folder: await _finishedFolder(root));
        final due = started.add(const Duration(days: 30));
        expect(only().soundUntil, due.millisecondsSinceEpoch);

        expect(await MeetingFolder.sweepSound(root, keep, now: due), 0);
        await made.drain();
        expect(only().stage, MeetingNoteStage.needsSpeech);

        expect(
          await MeetingFolder.sweepSound(
            root,
            keep,
            now: due.add(const Duration(minutes: 1)),
          ),
          1,
        );
        await made.drain();
        expect(only().stage, MeetingNoteStage.soundGone);
        expect(only().language, isNull);
        expect(only().soundUntil, due.millisecondsSinceEpoch);
        expect(only().transcript, isNull);
        expect(made.jobs, isEmpty);
        expect(await made.hasSound(only()), isFalse);
        final note = notes.notes.single.id;
        expect(await made.writeAgain(note, only(), language: 'de'), isFalse);

        chosen = 'en';
        await made.drain();
        expect(only().stage, MeetingNoteStage.soundGone);
        expect(heardIn, isEmpty);
      });

      test('picked up after a quit with its sound gone, it says so too, '
          'not that nobody was heard', () async {
        final made = writer(
          withFolders: true,
          disposedAfter: false,
          language: language,
          transcriber: () => _Speaks(words, speaks, chosen),
          keepSound: () => keep,
        );
        await record(made, folder: await _finishedFolder(root));
        made.dispose();
        await MeetingFolder.sweepSound(
          root,
          keep,
          now: started.add(const Duration(days: 45)),
        );
        final again = writer(
          withFolders: true,
          language: language,
          transcriber: () => _Speaks(words, speaks, chosen),
          keepSound: () => keep,
          on: MemoryLocalStore(),
        );
        await again.placerReady();
        expect(only().stage, MeetingNoteStage.soundGone);
        expect(
          only().soundUntil,
          started.add(const Duration(days: 30)).millisecondsSinceEpoch,
        );
      });
    });
  });

  test('quit in the middle: the next launch picks up where it was', () async {
    engine.script.add(const AnswerOffline());
    await record(writer());
    expect(only().stage, MeetingNoteStage.outline);

    // The next launch: the same files on disk, a new writer over them.
    now = now.add(const Duration(hours: 1));
    final next = writer();
    await next.drain();
    expect(only().stage, MeetingNoteStage.done);
    expect(next.jobs, isEmpty);
    expect(store.data['meetingNotes.v1'], isEmpty);
  });

  group('a quit before the jobs reached the disk', () {
    /// The first launch, gone while the words were being written down, its
    /// note saying so, and with no job left on disk to write them.
    Future<void> quitWhileWriting() async {
      final first = writer(disposedAfter: false, withFolders: true);
      words.hold = Completer<void>().future;
      unawaited(record(first));
      await _until(() => words.heard.isNotEmpty);
      first.dispose();
      words.hold = null;
      expect(only().stage, MeetingNoteStage.words);
      store.data.remove('meetingNotes.v1');
    }

    test('the next launch writes it up from its sound', () async {
      await quitWhileWriting();
      final next = writer(withFolders: true);
      await next.placerReady();
      expect(only().stage, MeetingNoteStage.done);
      expect(only().transcript!.segments, hasLength(6));
      expect(next.jobs, isEmpty);
    });

    test('with its sound gone, it says it couldn’t be written down, and '
        'offers nothing to try again', () async {
      await quitWhileWriting();
      await root.delete(recursive: true);
      final next = writer(withFolders: true);
      await next.placerReady();
      expect(only().stage, MeetingNoteStage.unwritten);
      expect(next.jobs, isEmpty);
      expect(await next.hasSound(only()), isFalse);
      expect(await next.writeAgain(notes.notes.single.id, only()), isFalse);
    });

    test('one another computer recorded is left to it', () async {
      await quitWhileWriting();
      await root.delete(recursive: true);
      final next = writer(withFolders: true, device: 'Desk Mac');
      await next.placerReady();
      expect(only().stage, MeetingNoteStage.words);
      expect(next.jobs, isEmpty);
    });

    test('a quit waits for the recording just ended to have its job on '
        'disk, not for its words', () async {
      final held = _HeldStore();
      final hanging = Completer<void>();
      final made = writer(on: held, withFolders: true);
      words.hold = hanging.future;
      final tracks = await MeetingFolder(await _finishedFolder(root)).finish();
      unawaited(made.add(tracks!, about));
      await made.flush();
      expect(held.onDisk['meetingNotes.v1'], hasLength(1));
      hanging.complete();
      // Its words go on being written from the folder: Windows can't delete
      // a file still open.
      await _until(() => made.jobs.isEmpty);
    });
  });

  group('a crash in the moment after a recording ended', () {
    /// A recording finished on disk whose note never reached it: the app
    /// went before the notes were written. [note] is the note it was going
    /// into, as the folder says.
    Future<Directory> ended({String? note}) async {
      final dir = await _finishedFolder(root);
      final manifest = File('${dir.path}/meeting.json');
      manifest.writeAsStringSync(
        jsonEncode({
          ...jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>,
          'placed': false,
          'note': ?note,
        }),
      );
      return dir;
    }

    Future<void> nextLaunch(
      MeetingNotes writer, {
      Future<CalendarEvent?> Function(DateTime)? meetingAt,
    }) => writer.placeUnplaced(
      about: (startedAt, event) => MeetingAbout(
        title: event?.title ?? 'Call at 10:15',
        startedAt: startedAt,
      ),
      meetingAt: meetingAt,
    );

    Future<void> placed(Directory dir) async {
      for (var i = 0; i < 200 && await MeetingFolder(dir).unplaced; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await MeetingFolder(dir).unplaced, isFalse);
    }

    test('no sweep takes it, the next launch writes its note, quietly, and '
        'the recording is still there afterwards', () async {
      now = DateTime.now().add(const Duration(hours: 1));
      final dir = await ended();
      final next = writer(withFolders: true);
      final news = <MeetingNoteNews>[];
      next.onNews = news.add;
      expect(await next.sweep(const {}), 0);

      await nextLaunch(next);
      expect(notes.notes.single.title, 'Call at 10:15');
      expect(only().stage, MeetingNoteStage.done);
      expect(only().transcript!.segments, hasLength(6));
      expect(
        only().folder,
        dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
      );
      expect(news, isEmpty, reason: 'the note is simply there');
      await placed(dir);
      expect(await next.sweep(notes.liveMeetingFolders), 0);
      expect(File('${dir.path}/call.m4a').existsSync(), isTrue);
      expect(File('${dir.path}/room.m4a').existsSync(), isTrue);

      await nextLaunch(writer(withFolders: true));
      expect(notes.notes, hasLength(1), reason: 'placed once');
    });

    /// The next launch's store: what the last one flushed, all it has.
    _HeldStore launchAfter(_HeldStore? last) => _HeldStore()
      ..data.addAll(last?.onDisk ?? const {})
      ..onDisk.addAll(last?.onDisk ?? const {});

    test('gone again at the next launch while writing it: the launch after '
        'makes the note with the recording in it, and leaves its words for '
        'Try again', () async {
      await ended();
      words.never = true;
      final gone = launchAfter(null);
      final first = writer(on: gone, disposedAfter: false, withFolders: true);
      unawaited(nextLaunch(first));
      await _until(() => words.heard.isNotEmpty);
      first.dispose();
      expect(only().stage, MeetingNoteStage.words);

      words
        ..never = false
        ..heard.clear();
      final last = writer(on: launchAfter(gone), withFolders: true);
      await nextLaunch(last);
      await last.placerReady();
      expect(notes.notes, hasLength(1));
      expect(only().stage, MeetingNoteStage.unwritten);
      expect(words.heard, isEmpty, reason: 'not tried a third time');
      expect(last.jobs, isEmpty);
      expect(await last.hasSound(only()), isTrue);

      expect(await last.writeAgain(notes.notes.single.id, only()), isTrue);
      await _until(() => only().stage == MeetingNoteStage.done);
      expect(only().transcript!.segments, hasLength(6));
    });

    test('a recording that takes the launch it ends in and the next with it '
        'as it is written up is given up on at the third', () async {
      words.never = true;
      _HeldStore? last;
      for (var launch = 0; launch < 2; launch++) {
        final store = launchAfter(last);
        final made = writer(on: store, disposedAfter: false, withFolders: true);
        words.heard.clear();
        unawaited(launch == 0 ? record(made) : made.placerReady());
        await _until(() => words.heard.isNotEmpty);
        made.dispose();
        last = store;
      }
      words
        ..never = false
        ..heard.clear();
      final third = writer(on: launchAfter(last), withFolders: true);
      await third.placerReady();
      expect(only().stage, MeetingNoteStage.unwritten);
      expect(words.heard, isEmpty);
    });

    test('a quit while it is written up is no crash: the next launch writes '
        'it up as ever', () async {
      words.never = true;
      _HeldStore? last;
      for (var launch = 0; launch < 3; launch++) {
        final store = launchAfter(last);
        final made = writer(on: store, disposedAfter: false, withFolders: true);
        words.heard.clear();
        unawaited(launch == 0 ? record(made) : made.placerReady());
        await _until(() => words.heard.isNotEmpty);
        await made.flush();
        made.dispose();
        last = store;
      }
      words.never = false;
      final next = writer(on: launchAfter(last), withFolders: true);
      await next.placerReady();
      expect(only().stage, MeetingNoteStage.done);
    });

    test('two left with no note both get theirs at the next launch', () async {
      for (final name in [
        '20270108T101500-a9ee088e',
        '20270108T141500-b1c2d3e4',
      ]) {
        final dir = await _finishedFolder(root, name: name);
        final manifest = File('${dir.path}/meeting.json');
        manifest.writeAsStringSync(
          jsonEncode({
            ...jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>,
            'placed': false,
          }),
        );
      }
      final made = writer(withFolders: true);
      final quick = made.placer!;
      made.placer = (ref, about, event) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return quick(ref, about, event);
      };
      await nextLaunch(made);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(made.waiting, isEmpty, reason: 'none left waiting');
      expect(notes.notes, hasLength(2));
    });

    test('its note deleted on purpose stays deleted', () async {
      final dir = await ended();
      final made = writer(withFolders: true);
      await nextLaunch(made);
      await placed(dir);
      notes.delete(notes.notes.single.id);

      await nextLaunch(writer(withFolders: true));
      expect(notes.notes, isEmpty);
    });

    test('its note deleted on purpose before the folder could say it had '
        'one stays deleted too', () async {
      final note = notes.create(body: 'Call at 10:15\n', authored: false);
      notes.delete(note.id);
      final dir = await ended(note: note.id);

      await nextLaunch(writer(withFolders: true));
      expect(notes.notes, isEmpty);
      expect(await MeetingFolder(dir).unplaced, isFalse);
    });

    test('one the app went with while its note was reaching the disk, the '
        'note then deleted on purpose, stays deleted', () async {
      final hanging = _HangingStore();
      final dir = await ended();
      unawaited(record(writer(on: hanging, withFolders: true), folder: dir));
      await _until(() => notes.notes.isNotEmpty);
      final noteId = notes.notes.single.id;
      for (var i = 0; i < 200; i++) {
        if (await MeetingFolder(dir).goingIntoNote != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await MeetingFolder(dir).goingIntoNote, noteId);
      expect(await MeetingFolder(dir).unplaced, isTrue);
      notes.delete(noteId);

      await nextLaunch(writer(withFolders: true));
      expect(notes.notes, isEmpty);
      expect(await MeetingFolder(dir).unplaced, isFalse);
      hanging.hold.complete();
    });

    test('one whose note reached the disk is noted as placed, not placed '
        'again', () async {
      final dir = await ended();
      await record(writer(withFolders: true), folder: dir);
      expect(notes.notes, hasLength(1));
      // Gone before its folder could say so.
      await ended();

      await nextLaunch(writer(withFolders: true));
      expect(await MeetingFolder(dir).unplaced, isFalse);
      expect(notes.notes, hasLength(1));
    });

    test('one of a meeting on the calendar goes into that meeting’s note, '
        'not a second one', () async {
      final work = calendar(outlookAccount, 'work', 'Work');
      final sync = event(
        work,
        'sync',
        DateTime(2027, 1, 8, 10),
        length: const Duration(hours: 1),
      );
      final meetingNote = notes.create(body: 'Event sync\n', authored: false);
      final dir = await ended();
      final made = writer(withFolders: true);
      final into = <String?>[];
      made.placer = (ref, about, event) async {
        into.add(event?.eventId);
        final id = event?.eventId == 'sync'
            ? meetingNote.id
            : notes.create(body: '${about.title}\n', authored: false).id;
        final note = notes.byId(id)!;
        notes.updateDocument(
          id,
          '${note.body}${NoteAttachmentRef.placeholder}\n',
          const [],
          [ref.copyWith(offset: note.body.length)],
        );
        return id;
      };
      DateTime? asked;
      await nextLaunch(
        made,
        meetingAt: (startedAt) async {
          asked = startedAt;
          return sync;
        },
      );
      expect(asked, DateTime(2027, 1, 8, 10, 15));
      expect(into, ['sync']);
      expect(notes.notes, hasLength(1));
      expect(
        notes.byId(meetingNote.id)!.attachments.whereType<NoteMeetingRef>(),
        hasLength(1),
      );
      await placed(dir);
    });

    test('one waiting for room for its note is left to wait', () async {
      await ended();
      final made = writer(withFolders: true)
        ..placer = ((_, _, _) async => null);
      await nextLaunch(made);
      expect(made.waiting, hasLength(1));
      await nextLaunch(made);
      expect(made.waiting, hasLength(1));
      expect(notes.notes, isEmpty);
    });

    test(
      'one waiting for room across launches is not counted as one they '
      'were gone while placing, and is written up once there is room',
      () async {
        final dir = await ended();
        int? tries() =>
            (jsonDecode(File('${dir.path}/meeting.json').readAsStringSync())
                    as Map<String, dynamic>)['placeTries']
                as int?;
        for (var launch = 0; launch < 3; launch++) {
          final made = writer(withFolders: true)
            ..placer = ((_, _, _) async => null);
          await nextLaunch(made);
          expect(made.waiting, hasLength(1));
        }
        expect(tries(), 1, reason: 'only the launch that found it unplaced');

        final roomy = writer(withFolders: true);
        await roomy.placerReady();
        expect(only().stage, MeetingNoteStage.done);
        await placed(dir);
      },
    );
  });

  test('a speech model that can never be had is tried again, not given up '
      'on at once', () async {
    words.fail = const TranscriberUnavailable(
      TranscriberReadiness.unsupported,
      'not on this computer',
    );
    final made = writer();
    await record(made);
    expect(only().stage, MeetingNoteStage.words);
    expect(made.jobs.single.attempts, 1);

    words.fail = null;
    now = now.add(MeetingNotes.longestWait);
    await made.drain();
    expect(only().stage, MeetingNoteStage.done);
  });

  test('words that never come are tried again, then said to be unwritten, '
      'and Try again writes them', () async {
    final made = writer(
      withFolders: true,
      wordsTakeAtMost: const Duration(milliseconds: 20),
    );
    words.never = true;
    await record(made);
    expect(only().stage, MeetingNoteStage.words);
    expect(made.jobs.single.attempts, 1);
    for (var i = 1; i < MeetingNotes.maxAttempts; i++) {
      now = now.add(MeetingNotes.longestWait);
      await made.drain();
    }
    expect(only().stage, MeetingNoteStage.unwritten);
    expect(made.jobs, isEmpty);
    expect(await made.hasSound(only()), isTrue);

    words.never = false;
    expect(await made.writeAgain(notes.notes.single.id, only()), isTrue);
    await _until(() => only().stage == MeetingNoteStage.done);
    expect(only().transcript!.segments, hasLength(6));
  });

  test('no room for a note: it waits, says so once, even after a quit, '
      'and gets its note once there is room', () async {
    var room = false;
    var said = 0;
    MeetingNotes limited() {
      final made = writer();
      final place = made.placer!;
      made
        ..placer = ((ref, about, event) async =>
            room ? place(ref, about, event) : null)
        ..noRoom = (() => said++);
      return made;
    }

    final first = limited();
    await record(first);
    expect(notes.notes, isEmpty);
    expect(first.waiting, hasLength(1));
    expect(said, 1);
    await first.placerReady();
    expect(said, 1, reason: 'said once');

    // The next launch: the same store, the recording still waiting.
    final next = limited();
    await next.placerReady();
    await next.placerReady();
    expect(next.waiting, hasLength(1));
    expect(said, 1, reason: 'not again after a quit');

    room = true;
    await next.placerReady();
    expect(next.waiting, isEmpty);
    expect(only().stage, MeetingNoteStage.done);
    expect(only().transcript!.segments, hasLength(6));
  });

  // KAP-1009: the sweep that takes a recording once no note holds it asks
  // the writer first, for one waiting for a note holds none yet.
  test('a writer holds the recordings waiting for a note and those being '
      'written up, read back after a quit', () async {
    String nameOf(Directory dir) =>
        dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty);

    final waiting = await _finishedFolder(root);
    final first = writer(disposedAfter: false)
      ..placer = ((_, _, _) async => null);
    await record(first, folder: waiting);
    expect(await first.held(), {nameOf(waiting)});
    first.dispose();
    final next = writer()..placer = ((_, _, _) async => null);
    expect(await next.held(), {nameOf(waiting)});

    final hanging = Completer<void>();
    words.hold = hanging.future;
    final writing = await _finishedFolder(
      root,
      name: '20270108T111500-b9ee088e',
    );
    final made = writer();
    unawaited(record(made, folder: writing));
    await _until(() => made.jobs.isNotEmpty);
    expect(await made.held(), containsAll([nameOf(writing)]));
    hanging.complete();
    await _until(() => made.jobs.isEmpty);
    expect(await made.held(), isNot(contains(nameOf(writing))));
  });

  // KAPY-299: a job that waits for the speech model is not worked again
  // until a drain, so its note leaving Recently deleted has to let go of
  // the recording by itself.
  test('a recording being written up stays held while its note is in '
      'Recently deleted, and is let go once the note is gone', () async {
    String nameOf(Directory dir) =>
        dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final hanging = Completer<void>();
    words.hold = hanging.future;
    final writing = await _finishedFolder(root);
    final made = writer();
    unawaited(record(made, folder: writing));
    await _until(() => made.jobs.isNotEmpty);
    final noteId = made.jobs.single.noteId;
    expect(await made.held(), {nameOf(writing)});

    notes.trashAll([noteId]);
    expect(notes.byId(noteId)!.isTrashed, isTrue);
    expect(await made.held(), {
      nameOf(writing),
    }, reason: 'Restore brings the note back with its recording');

    notes.delete(noteId);
    expect(made.jobs, hasLength(1), reason: 'not worked again yet');
    expect(await made.held(), isEmpty);
    hanging.complete();
  });

  test('the account\'s data removed, a writer lets go of every recording, '
      'and the next launch has none', () async {
    final first = writer(disposedAfter: false)
      ..placer = ((_, _, _) async => null);
    await record(first);
    expect(first.waiting, hasLength(1));

    first.forgetEverything();
    expect(first.waiting, isEmpty);
    expect(first.jobs, isEmpty);
    expect(await first.held(), isEmpty);
    first.dispose();
    final next = writer();
    await next.placerReady();
    expect(await next.held(), isEmpty);
    expect(notes.notes, isEmpty);

    final hanging = Completer<void>();
    words.hold = hanging.future;
    final writing = writer();
    unawaited(
      record(
        writing,
        folder: await _finishedFolder(root, name: '20270108T111500-b9ee088e'),
      ),
    );
    await _until(() => writing.jobs.isNotEmpty);
    writing.forgetEverything();
    expect(writing.jobs, isEmpty);
    expect(await writing.held(), isEmpty);
    hanging.complete();
  });

  test('a sweep takes the recordings made here that neither a note nor the '
      'writer holds', () async {
    now = DateTime.now().add(const Duration(hours: 1));
    final waiting = await _finishedFolder(root);
    final noted = await _finishedFolder(root, name: '20270108T111500-b9ee088e');
    final unheld = await _finishedFolder(
      root,
      name: '20270108T121500-c9ee088e',
    );
    final made = writer(withFolders: true)..placer = ((_, _, _) async => null);
    await record(made, folder: waiting);
    expect(made.waiting, hasLength(1));

    expect(await made.sweep({'20270108T111500-b9ee088e'}), 1);
    expect(waiting.existsSync(), isTrue, reason: 'waiting for its note');
    expect(noted.existsSync(), isTrue, reason: 'its note holds it');
    expect(unheld.existsSync(), isFalse);
    expect(await writer().sweep(const {}), 0, reason: 'no folders: no sweep');
  });

  test('a sweep takes a fresh recording at once only when its note was '
      'deleted for good', () async {
    now = DateTime.now();
    final fresh = await _finishedFolder(root);
    final name = fresh.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final made = writer(withFolders: true);
    expect(await made.sweep(const {}), 0, reason: 'its half hour');
    expect(fresh.existsSync(), isTrue);
    expect(await made.sweep(const {}, {name}), 1);
    expect(fresh.existsSync(), isFalse);
  });

  test('after a quit, the window being ready places what waited, now there '
      'is room', () async {
    var room = false;
    MeetingNotes limited() {
      final made = writer();
      final place = made.placer!;
      made.placer = ((ref, about, event) async =>
          room ? place(ref, about, event) : null);
      return made;
    }

    final first = limited();
    await record(first);
    expect(first.waiting, hasLength(1));

    room = true;
    final next = limited();
    await next.placerReady();
    expect(next.waiting, isEmpty);
    expect(only().stage, MeetingNoteStage.done);
  });

  test('the sound is found only in a folder this computer named', () async {
    final made = MeetingNotes(
      store: store,
      notes: notes,
      transcriber: () => words,
      ai: () => ai,
      device: () => 'Sanjay’s MacBook Air',
      now: () => now,
      folders: () async => root,
    );
    addTearDown(made.dispose);
    final folder = await _finishedFolder(root);
    NoteMeetingRef named(String name) => NoteMeetingRef(
      offset: 0,
      hash: '${NoteMeetingRef.hashPrefix}$name',
      key: Uint8List(32),
      startedAt: 0,
      durationMs: 0,
      stage: MeetingNoteStage.done,
    );

    final name = folder.path.split('/').last;
    expect(name, '20270108T101500-a9ee088e');
    final found = await made.soundOf(named(name));
    expect(found?.call, isNotNull);
    for (final name in [
      '..',
      '../$name',
      r'..\20270108T101500-a9ee088e',
      '20270108T101500-a9ee088e/..',
      '20270108T101500-A9EE088E',
      '',
    ]) {
      expect(await made.soundOf(named(name)), isNull, reason: name);
    }
  });

  test('a name that climbs out of the recordings folder finds nothing, even '
      'where a recording sits above it', () async {
    final folder = await _finishedFolder(root);
    final inner = Directory('${folder.path}/inner')..createSync();
    final made = MeetingNotes(
      store: store,
      notes: notes,
      transcriber: () => words,
      ai: () => ai,
      device: () => 'Sanjay’s MacBook Air',
      now: () => now,
      folders: () async => inner,
    );
    addTearDown(made.dispose);
    final ref = NoteMeetingRef(
      offset: 0,
      hash: '${NoteMeetingRef.hashPrefix}..',
      key: Uint8List(32),
      startedAt: 0,
      durationMs: 0,
      stage: MeetingNoteStage.done,
    );
    expect(await made.soundOf(ref), isNull);
  });

  test('a deleted note lets its meeting go', () async {
    ai = null;
    words.ready = TranscriberReadiness.needsDownload;
    final made = writer();
    await record(made);
    notes.delete(notes.notes.single.id);
    words.ready = TranscriberReadiness.ready;
    await made.drain();
    expect(made.jobs, isEmpty);
    expect(words.heard, isEmpty);
  });

  test(
    'a speech model that fails is asked again later, then given up',
    () async {
      words.fail = Exception('decoder fell over');
      final made = writer();
      await record(made);
      expect(only().stage, MeetingNoteStage.words);
      for (var i = 1; i < MeetingNotes.maxAttempts; i++) {
        now = now.add(MeetingNotes.longestWait);
        await made.drain();
      }
      expect(made.jobs, isEmpty);
      // Given up, the block no longer says the words are being written.
      expect(only().stage, isNot(MeetingNoteStage.words));
    },
  );

  test('offline for longer than the retries: the outline still comes once '
      'the computer is back', () async {
    for (var i = 0; i < MeetingNotes.maxAttempts + 2; i++) {
      engine.script.add(const AnswerOffline());
    }
    final made = writer();
    await record(made);
    expect(only().stage, MeetingNoteStage.outline);
    for (var i = 0; i < MeetingNotes.maxAttempts + 2; i++) {
      now = now.add(MeetingNotes.longestWait);
      await made.drain();
    }
    expect(only().stage, MeetingNoteStage.done);
    expect(only().outline, isNotNull);
    expect(made.jobs, isEmpty);
  });

  test('two hours long: every word in place, the outline in parts', () async {
    final pieces = [
      const MeetingPiece(Duration.zero, Duration(minutes: 70)),
      const MeetingPiece(Duration(minutes: 72), Duration(minutes: 48)),
    ];
    final long = [
      for (var i = 0; i < 1800; i++)
        TranscriptSegment(
          s: i * 3900,
          e: i * 3900 + 3000,
          t: 'Line $i of a long meeting about the launch.',
        ),
    ];
    words = _Words({'call.m4a': long});
    final made = writer();
    await record(
      made,
      folder: await _finishedFolder(root, room: false, pieces: pieces),
    );
    final ref = only();
    expect(ref.durationMs, const Duration(hours: 2).inMilliseconds);
    expect(ref.gaps, [(70 * 60000, 2 * 60000)]);
    final written = ref.transcript!.segments;
    expect(written, hasLength(1800));
    expect(written.last.s, 1799 * 3900 + 2 * 60000);
    expect(ref.outline, isNotNull);
    expect(engine.asked.length, greaterThan(2));
  });

  group('what the live control is told', () {
    List<MeetingNoteNews> told(MeetingNotes writer) {
      final news = <MeetingNoteNews>[];
      writer.onNews = news.add;
      return news;
    }

    test('a recording that just ended: Writing, then ready once, with what '
        'its note holds', () async {
      final made = writer();
      final news = told(made);
      await record(made);
      expect(news, hasLength(2));
      final writing = news.first as MeetingNoteWriting;
      expect(writing.about.title, 'Weekly design sync');
      expect(writing.left, isNull, reason: 'nothing written here before');
      expect(writing.notes, isTrue);
      final settled = news.last as MeetingNoteSettled;
      expect(settled.noteId, writing.noteId);
      expect(settled.ref.outline!.todos, hasLength(2));
      expect(settled.ref.durationMs, 28826 + 29760);
    });

    test('the app going while a recording is written down: nothing more is '
        'told or saved', () async {
      final made = writer(disposedAfter: false);
      final news = told(made);
      String? saved;
      words.during = () {
        if (saved != null) return;
        saved = jsonEncode(store.data);
        made.dispose();
      };
      await record(made);
      expect(saved, isNotNull);
      expect(news.whereType<MeetingNoteSettled>(), isEmpty);
      expect(jsonEncode(store.data), saved);
    });

    test('the app going as a recording is placed: no Writing, and nothing '
        'is written down', () async {
      final made = writer(disposedAfter: false);
      final news = told(made);
      var gone = false;
      words.asked = () {
        if (gone) return;
        gone = true;
        made.dispose();
      };
      await record(made);
      expect(gone, isTrue);
      expect(news, isEmpty);
      expect(words.heard, isEmpty);
    });

    test('the next one says how long, from how long the last took', () async {
      final made = writer();
      final news = told(made);
      words.during = () => now = now.add(const Duration(seconds: 6));
      await record(made);
      await record(
        made,
        folder: await _finishedFolder(root, name: '20270108T110000-b9ee088e'),
      );
      final timed = news.whereType<MeetingNoteWriting>().last;
      expect(timed.left, const Duration(seconds: 12));
    });

    test('no internet: ready with the words, and nothing more once the '
        'summary comes', () async {
      engine.script.add(const AnswerOffline());
      final made = writer();
      final news = told(made);
      await record(made);
      final settled = news.whereType<MeetingNoteSettled>().single;
      expect(settled.ref.transcript, isNotNull);
      expect(settled.ref.outline, isNull);
      now = now.add(MeetingNotes.firstWait);
      await made.drain();
      expect(only().outline, isNotNull);
      expect(news.whereType<MeetingNoteSettled>(), hasLength(1));
    });

    test(
      'no speech on this computer: ready, with only the recording',
      () async {
        words.ready = TranscriberReadiness.needsDownload;
        final made = writer();
        final news = told(made);
        await record(made);
        expect(news.whereType<MeetingNoteWriting>(), isEmpty);
        final settled = news.whereType<MeetingNoteSettled>().single;
        expect(settled.ref.transcript, isNull);
        expect(settled.ref.stage, MeetingNoteStage.needsSpeech);
      },
    );

    test('no Kapy AI: Writing says only the words are coming', () async {
      ai = null;
      final made = writer();
      final news = told(made);
      await record(made);
      expect((news.first as MeetingNoteWriting).notes, isFalse);
      final settled = news.whereType<MeetingNoteSettled>().single;
      expect(settled.ref.transcript, isNotNull);
      expect(settled.ref.outline, isNull);
    });

    test('given up on: ready once, with only the recording', () async {
      words.fail = Exception('decoder fell over');
      final made = writer();
      final news = told(made);
      await record(made);
      expect(news.whereType<MeetingNoteSettled>(), isEmpty);
      for (var i = 1; i < MeetingNotes.maxAttempts; i++) {
        now = now.add(MeetingNotes.longestWait);
        await made.drain();
      }
      expect(made.jobs, isEmpty);
      final settled = news.whereType<MeetingNoteSettled>().single;
      expect(settled.ref.stage, MeetingNoteStage.unwritten);
    });

    test('how long counts every track, and keeps the earlier times in '
        'mind', () async {
      final made = writer();
      final news = told(made);
      words.during = () => now = now.add(const Duration(seconds: 6));
      await record(made);
      words.during = () => now = now.add(const Duration(seconds: 18));
      await record(
        made,
        folder: await _finishedFolder(root, name: '20270108T110000-b9ee088e'),
      );
      await record(
        made,
        folder: await _finishedFolder(
          root,
          room: false,
          name: '20270108T120000-c9ee088e',
        ),
      );
      final timed = news.whereType<MeetingNoteWriting>().last;
      expect(timed.left, const Duration(seconds: 12));
    });

    test(
      'a recording that waited for room is written up without a word',
      () async {
        final made = writer();
        final place = made.placer!;
        made.placer = (ref, about, event) async => null;
        final news = told(made);
        await record(made);
        expect(made.waiting, hasLength(1));
        made.placer = place;
        await made.placerReady();
        expect(only().stage, MeetingNoteStage.done);
        expect(news, isEmpty);
      },
    );

    test(
      'a recording picked up after a quit is written up without a word',
      () async {
        final made = writer();
        final news = told(made);
        final tracks = await MeetingFolder(
          await _finishedFolder(root),
        ).finish();
        await made.add(tracks!, about, announce: false);
        expect(only().stage, MeetingNoteStage.done);
        expect(news, isEmpty);
      },
    );
  });
}
