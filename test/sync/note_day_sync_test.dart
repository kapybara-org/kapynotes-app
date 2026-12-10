import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/sync/sync_api.dart';

import 'fake_server.dart';
import 'record_device.dart';

void main() {
  late FakeServer server;

  setUp(() => server = FakeServer());

  Map<String, ({WireTaskRecord record, int seq})> stored() =>
      server.tasks['user-1'] ?? {};

  String dayRecordOf(String noteId) => sharedVault().noteDayRecordId(noteId);

  Future<(Device, Device)> pair() async {
    final laptop = Device(server, name: 'laptop');
    final phone = Device(server, name: 'phone');
    await laptop.boot();
    await phone.boot();
    return (laptop, phone);
  }

  Future<void> passes(List<Device> devices) async {
    for (final d in devices) {
      await d.pass();
    }
  }

  void expectSettled(Device a, Device b) {
    expect(a.days.owed, isEmpty, reason: a.name);
    expect(b.days.owed, isEmpty, reason: b.name);
  }

  test('a time reaches the other device, moves there, and goes', () async {
    final (a, b) = await pair();
    final note = a.notes.create(body: 'Call the bank');
    await passes([a, b]);

    expect(
      a.days.setTime(note.id, DateTime(2026, 11, 21), 600, alert: true),
      isTrue,
    );
    await passes([a, b]);
    expect(b.days.dayOf(note.id), DateTime(2026, 11, 21));
    expect(b.days.timeOf(note.id), const NoteTime(600, alert: true));

    b.days.setTime(note.id, DateTime(2026, 11, 21), 600, alert: false);
    await passes([b, a]);
    expect(a.days.timeOf(note.id), const NoteTime(600, alert: false));

    b.days.setDay(note.id, DateTime(2026, 11, 22));
    await passes([b, a]);
    expect(a.days.dayOf(note.id), DateTime(2026, 11, 22));
    expect(a.days.timeOf(note.id), const NoteTime(600, alert: false));

    a.days.clearTime(note.id);
    await passes([a, b]);
    expect(b.days.timeOf(note.id), isNull);
    expect(b.days.dayOf(note.id), DateTime(2026, 11, 22));
    expectSettled(a, b);
    a.dispose();
    b.dispose();
  });

  test('a meeting link outlives every day edit, on both devices', () async {
    final (a, b) = await pair();
    final note = a.notes.create(body: 'Standup');
    await passes([a, b]);
    const meeting = NoteMeeting(
      source: MeetingSource.apple,
      calendar: 'work',
      event: 'standup-1',
      title: 'Standup',
      start: 1765353600000,
      end: 1765355400000,
      people: [MeetingPerson(name: 'Asha', email: '')],
    );

    a.days.setDay(note.id, DateTime(2026, 12, 10));
    expect(a.days.setMeeting(note.id, meeting), isTrue);
    await passes([a, b]);
    final record = sharedVault().noteMeetingRecordId(note.id);
    expect(stored().keys, contains(record));
    expect(record, isNot(dayRecordOf(note.id)));
    expect(b.days.meetingOf(note.id), meeting);

    b.days.setDay(note.id, DateTime(2026, 12, 11));
    await passes([b, a]);
    expect(a.days.meetingOf(note.id), meeting, reason: 'moved');
    a.days.clearDay(note.id);
    await passes([a, b]);
    expect(b.days.dayOf(note.id), isNull);
    expect(b.days.meetingOf(note.id), meeting, reason: 'cleared');
    b.days.setDay(note.id, DateTime(2026, 12, 12));
    await passes([b, a]);
    expect(a.days.meetingOf(note.id), meeting, reason: 'given again');
    expect(a.days.owedMeetings, isEmpty);
    expect(b.days.owedMeetings, isEmpty);

    b.days.setMeeting(note.id, null);
    await passes([b, a]);
    expect(a.days.meetingOf(note.id), isNull, reason: 'unlinked');
    expect(stored()[record]!.record.deletedAt, isNull);
    expectSettled(a, b);
    a.dispose();
    b.dispose();
  });

  test(
    'a day reaches another device, under an id that names no note',
    () async {
      final (a, b) = await pair();
      final note = a.notes.create(body: 'Plan Friday');
      await passes([a, b]);

      expect(a.days.setDay(note.id, DateTime(2026, 11, 21)), isTrue);
      await passes([a, b]);
      final record = dayRecordOf(note.id);
      expect(stored().keys, contains(record));
      expect(record, isNot(note.id));
      expect(stored()[record]!.record.deletedAt, isNull);
      expect(b.days.dayOf(note.id), DateTime(2026, 11, 21));
      expectSettled(a, b);
      a.dispose();
      b.dispose();
    },
  );

  test(
    'clearing reaches the other device, and the note goes back to its last edit',
    () async {
      final (a, b) = await pair();
      final note = a.notes.create(body: 'Plan Friday');
      a.days.setDay(note.id, DateTime(2026, 11, 13));
      await passes([a, b]);
      expect(b.days.dayOf(note.id), DateTime(2026, 11, 13));

      expect(a.days.clearDay(note.id), isTrue);
      await passes([a, b]);
      expect(b.days.dayOf(note.id), isNull);
      expectSettled(a, b);
      a.dispose();
      b.dispose();
    },
  );

  test(
    'a note deleted for good takes its day and meeting off the server',
    () async {
      final (a, b) = await pair();
      final note = a.notes.create(body: 'Old plan');
      a.days.setDay(note.id, DateTime(2026, 11, 21));
      a.days.setMeeting(
        note.id,
        const NoteMeeting(
          source: MeetingSource.microsoft,
          calendar: 'c',
          event: 'e',
          title: 'Plan',
          start: 1,
          end: 2,
        ),
      );
      await passes([a, b]);
      expect(b.days.noteIds, [note.id]);
      expect(b.days.meetingOf(note.id), isNotNull);

      a.notes.delete(note.id);
      await passes([a, b]);
      expect(stored()[dayRecordOf(note.id)]!.record.deletedAt, isNotNull);
      final meeting = sharedVault().noteMeetingRecordId(note.id);
      expect(stored()[meeting]!.record.deletedAt, isNotNull);
      expect(a.days.noteIds, isEmpty);
      expect(b.days.noteIds, isEmpty);
      expect(a.days.meetingNoteIds, isEmpty);
      expect(b.days.meetingNoteIds, isEmpty);
      expectSettled(a, b);
      a.dispose();
      b.dispose();
    },
  );

  test(
    'a day given after a fast clock cleared the note stays, on every device',
    () async {
      final (a, b) = await pair();
      final note = b.notes.create(body: 'Plan');
      a.days.setDay(note.id, DateTime(2026, 11, 21));
      await passes([a, b]);

      a.clock = a.clock.add(const Duration(minutes: 4));
      a.days.clearDay(note.id);
      await passes([a, b]);
      expect(b.days.dayOf(note.id), isNull);

      b.days.setDay(note.id, DateTime(2026, 11, 23));
      await passes([b, a, b]);
      expect(a.days.dayOf(note.id), DateTime(2026, 11, 23));
      expect(b.days.dayOf(note.id), DateTime(2026, 11, 23));
      expectSettled(a, b);
      a.dispose();
      b.dispose();
    },
  );

  test('a build from before days keeps the day and never writes one', () async {
    final newer = Device(server, name: 'laptop');
    final older = Device(server, name: 'phone', withDays: false);
    await newer.boot();
    await older.boot();
    final note = newer.notes.create(body: 'Plan Friday');
    newer.days.setDay(note.id, DateTime(2026, 11, 21));
    await passes([newer, older]);
    final record = dayRecordOf(note.id);
    final before = (stored()[record]!.seq, stored()[record]!.record.updatedAt);
    expect(
      (older.store.data['tags.v1'] as Map)['unknown'] as List,
      contains(predicate((entry) => (entry as Map)['id'] == record)),
      reason: 'kept by id and time alone',
    );

    older.notes.updateBody(note.id, 'Plan Friday and Saturday');
    older.notes.create(body: 'Another');
    newer.notes.updateBody(note.id, 'Plan Saturday');
    server.taskPushes.clear();
    await passes([older, newer, older]);

    expect((stored()[record]!.seq, stored()[record]!.record.updatedAt), before);
    expect(
      server.taskPushes.expand((ids) => ids),
      isNot(contains(record)),
      reason: 'a build from before days never writes one',
    );
    expect(newer.days.dayOf(note.id), DateTime(2026, 11, 21));
    expect(older.days.noteIds, isEmpty);
    newer.dispose();
    older.dispose();
  });

  group('a blank new note', () {
    Note blank(Device d) =>
        d.notes.create(body: Note.blankBody, authored: false);
    Iterable<String> pushed() => server.taskPushes.expand((ids) => ids);

    test('given a day and deleted while blank, sends nothing of it', () async {
      final (laptop, phone) = await pair();
      final left = blank(laptop);
      laptop.days.setDay(left.id, DateTime(2026, 11, 23));
      await laptop.pass();
      expect(pushed(), isNot(contains(dayRecordOf(left.id))));

      laptop.notes.deleteAll([left.id]);
      await passes([laptop, phone]);
      expect(server.rows, isEmpty);
      expect(stored(), isEmpty);
      expect(pushed(), isNot(contains(dayRecordOf(left.id))));
      expect(laptop.days.owed, isEmpty);
      expect(laptop.days.noteIds, isEmpty);
      laptop.dispose();
      phone.dispose();
    });

    test(
      'given a day while blank, the day goes with its first letter',
      () async {
        final (laptop, phone) = await pair();
        final dated = blank(laptop);
        laptop.days.setDay(dated.id, DateTime(2026, 11, 23));
        await laptop.pass();
        expect(server.rows, isEmpty);
        expect(stored(), isEmpty);
        expect(laptop.days.owed.map((item) => item.key), [dated.id]);

        laptop.notes.updateBody(dated.id, '${Note.blankBody}Plan');
        await laptop.pass();
        expect(server.rows.keys.toSet(), {dated.id});
        expect(stored().keys.toSet(), {dayRecordOf(dated.id)});
        expect(laptop.days.owed, isEmpty);

        await phone.pass();
        expect(phone.days.dayOf(dated.id), DateTime(2026, 11, 23));
        laptop.dispose();
        phone.dispose();
      },
    );
  });
}
