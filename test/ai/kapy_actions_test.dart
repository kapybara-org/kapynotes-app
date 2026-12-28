import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_actions.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/task_index.dart';

import '../mcp/mcp_test_helpers.dart';

class _Host implements KapyHost {
  final calls = <String>[];
  final times = <TaskTime>[];
  final days = <DateTime>[];
  bool timesWork = false;

  @override
  bool hiddenOpen = false;

  @override
  void openNote(String id) => calls.add('note:$id');

  @override
  void openDay(DateTime day) => calls.add('day:${day.month}-${day.day}');

  @override
  void openRecap(String kind, DateTime day) => calls.add('recap:$kind');

  @override
  void openSettings(String place, String? row) =>
      calls.add('settings:$place:$row');

  @override
  Future<void> take(KapyStep step) async => calls.add('take:${step.kind.name}');

  @override
  Future<List<String>> accountFacts() async => const [];

  @override
  Future<bool> timeTask(String noteId, String words, TaskTime time) async {
    calls.add('time:$words');
    times.add(time);
    return timesWork;
  }

  @override
  Future<bool> dayTask(String noteId, String words, DateTime day) async {
    calls.add('day-only:$words');
    days.add(day);
    return timesWork;
  }
}

void main() {
  late McpFixture f;
  late _Host host;
  final offered = {for (final spec in kapyActionSpecs()) spec.name};

  setUp(() async {
    f = McpFixture();
    await f.tags.load();
    await f.folders.load();
    host = _Host();
  });

  Future<KapyActionsDone> take(
    List<KapyAction> actions, {
    Set<String>? within,
    Set<String>? only,
    KapyAsked? asked,
  }) => takeKapyActions(
    actions,
    library: f.library,
    offered: only ?? {...offered, 'set_setting', 'open_settings'},
    host: host,
    within: within,
    asked: asked,
  );

  KapyAsked askedAt(
    String question,
    DateTime now, {
    bool time = true,
    bool talk = false,
  }) => (
    question: question,
    now: now,
    markdownNote: true,
    files: const <String>[],
    media: () async => const [],
    timeTask: time ? host.timeTask : null,
    dayTask: time ? host.dayTask : null,
    talk: talk,
  );

  KapyAction act(String name, [Map<String, Object?> input = const {}]) =>
      (name: name, input: input);

  test('a reply’s actions read as written, as text or as an object', () {
    final actions = parseKapyActions([
      {'do': 'pin_note', 'input': '{"note": "Trip budget", "pinned": true}'},
      {
        'do': 'open_day',
        'input': {'day': '2026-12-01'},
      },
      {'do': 'pin_note', 'input': 'not json'},
      {'do': 42, 'input': '{}'},
      'nonsense',
    ]);
    expect(actions, hasLength(2));
    expect(actions.first.input, {'note': 'Trip budget', 'pinned': true});
    expect(actions.last.name, 'open_day');
    expect(parseKapyActions(null), isEmpty);
    expect(
      parseKapyActions([
        for (var i = 0; i < 30; i++) {'do': 'pin_note', 'input': '{}'},
      ]),
      hasLength(kapyActionsMax),
    );
  });

  test('note actions go through the shared tools, by title, with one Undo '
      'for all of them', () async {
    final old = f.notes.create(body: 'Old list\nmilk', authored: false).id;
    final done = await take([
      act('pin_note', {'note': 'Trip budget', 'pinned': true}),
      act('tag_note', {
        'note': 'Trip budget',
        'add': ['Travel'],
      }),
      act('add_task', {'note': 'Trip budget', 'text': 'Book hotel'}),
      act('tick_task', {'task': 'Book taxi', 'done': true}),
      act('rename_note', {'note': 'Old list', 'title': 'Shopping'}),
      act('folder', {'action': 'create', 'name': 'Trips'}),
      act('file_note', {'note': 'Trip budget', 'folder': 'Trips'}),
      act('set_setting', {'setting': 'light_or_dark', 'value': 'Dark'}),
    ]);
    expect(done.refused, isEmpty);
    expect(done.done, hasLength(8));
    final note = f.notes.byId(f.plain)!;
    expect(f.notes.pinnedNoteIds, contains(f.plain));
    expect(note.body, contains('Book hotel'));
    expect(note.body, contains('☑ Book taxi'));
    expect(f.tags.tagsOf(f.plain).map((tag) => tag.name.v), ['Travel']);
    expect(f.folders.tree.folderOf(f.plain), isNotNull);
    expect(f.prefs.appearance, AppearanceMode.dark);

    expect(done.undo!.possible(), isTrue);
    done.undo!.run();
    final back = f.notes.byId(f.plain)!;
    expect(f.notes.pinnedNoteIds, isNot(contains(f.plain)));
    expect(back.body, isNot(contains('Book hotel')));
    expect(back.body, contains('☐ Book taxi'));
    expect(f.tags.tagsOf(f.plain), isEmpty);
    expect(f.folders.tree.folderOf(f.plain), isNull);
    expect(f.prefs.appearance, isNot(AppearanceMode.dark));
    expect(f.notes.byId(old)!.title, 'Old list');
  });

  group('a task added to a note that exists, with its date (KAP-1006)', () {
    final saturday = DateTime(2026, 12, 26, 10);
    Map<String, Object?> task(
      String text,
      String words,
      String date, [
      String? time,
    ]) => {
      'note': 'Trip budget',
      'text': text,
      'when': {'words': words, 'date': date, 'time': time},
    };

    test('a day alone, with no reminder asked for, puts the task on that day '
        'with no hour (KAP-1034)', () async {
      host.timesWork = true;
      final done = await take(
        [act('add_task', task('Book hotel', 'on Monday', '2026-12-28'))],
        asked: askedAt('Add book hotel to my trip budget on Monday', saturday),
      );
      expect(done.refused, isEmpty);
      expect(host.days.single, DateTime(2026, 12, 28));
      expect(host.times, isEmpty, reason: 'no hour nobody asked for');
      expect(f.notes.byId(f.plain)!.body, contains('Book hotel'));
      expect(f.notes.byId(f.plain)!.body, isNot(contains('28 Dec')));
    });

    test('a day alone with "remind me" is 9:00, with Remind me on', () async {
      host.timesWork = true;
      final done = await take([
        act('add_task', task('Book hotel', 'on Monday', '2026-12-28')),
      ], asked: askedAt('Remind me to book the hotel on Monday', saturday));
      expect(done.refused, isEmpty);
      expect(host.days, isEmpty);
      expect(host.times.single.day, DateTime(2026, 12, 28));
      expect(host.times.single.minute, 9 * 60);
      expect(host.times.single.alert, isTrue);
      expect(f.notes.byId(f.plain)!.body, contains('Book hotel'));
      expect(f.notes.byId(f.plain)!.body, isNot(contains('28 Dec')));
    });

    test('a day and a time is that time', () async {
      host.timesWork = true;
      await take(
        [
          act(
            'add_task',
            task('Call the hotel', 'tomorrow at 6 pm', '2026-12-27', '18:00'),
          ),
        ],
        asked: askedAt(
          'Remind me to call the hotel tomorrow at 6 pm',
          saturday,
        ),
      );
      expect(host.times.single.day, DateTime(2026, 12, 27));
      expect(host.times.single.minute, 18 * 60);
    });

    test('"remind me" for today once 9:00 has gone is the next whole hour, '
        'and today alone with no reminder is today with no hour', () async {
      host.timesWork = true;
      await take([
        act('add_task', task('Pack', 'today', '2026-12-26')),
      ], asked: askedAt('Remind me to pack today', saturday));
      expect(
        host.times.single,
        TaskTime(DateTime(2026, 12, 26), 11 * 60, alert: true),
      );
      await take([
        act('add_task', task('Pack', 'today', '2026-12-26')),
      ], asked: askedAt('Add pack to my trip budget today', saturday));
      expect(host.days.single, DateTime(2026, 12, 26));
      expect(host.times, hasLength(1));
    });

    test(
      'a time already gone today keeps the date in the words instead',
      () async {
        await take(
          [
            act(
              'add_task',
              task('Pack', 'today at 8 am', '2026-12-26', '08:00'),
            ),
          ],
          asked: askedAt('Add pack to my trip budget today at 8 am', saturday),
        );
        expect(host.times, isEmpty);
        expect(f.notes.byId(f.plain)!.body, contains('Pack · 26 Dec 2026, '));
      },
    );

    test('a date only the model wrote, not the person, is never set', () async {
      await take([
        act('add_task', task('Book hotel', 'on Friday', '2027-01-01')),
      ], asked: askedAt('Add book hotel to my trip budget', saturday));
      expect(host.times, isEmpty);
      final body = f.notes.byId(f.plain)!.body;
      expect(body, contains('Book hotel'));
      expect(body, isNot(contains('Jan')));
    });

    test('without a way to time it, the date goes in the words', () async {
      await take([
        act('add_task', task('Book hotel', 'on Monday', '2026-12-28')),
      ], asked: askedAt('Add book hotel on Monday', saturday, time: false));
      expect(host.times, isEmpty);
      expect(f.notes.byId(f.plain)!.body, contains('Book hotel · 28 Dec 2026'));
    });

    test('and Undo takes the task out', () async {
      host.timesWork = true;
      final done = await take([
        act('add_task', task('Book hotel', 'on Monday', '2026-12-28')),
      ], asked: askedAt('Add book hotel on Monday', saturday));
      done.undo!.run();
      expect(f.notes.byId(f.plain)!.body, isNot(contains('Book hotel')));
    });

    group('in a talk, which reading of the day wins', () {
      Future<({DateTime day, int? minute})> timed(
        String question,
        Map<String, Object?> when, {
        required bool talk,
      }) async {
        host.timesWork = true;
        await take([
          act('add_task', {
            'note': 'Trip budget',
            'text': 'Book the train',
            'when': when,
          }),
        ], asked: askedAt(question, saturday, talk: talk));
        return host.times.isEmpty
            ? (day: host.days.last, minute: null)
            : (day: host.times.last.day, minute: host.times.last.minute);
      }

      test('a weekday the talk settled on later is the model\'s day', () async {
        final time = await timed(
          'Okay, Monday it is. Add a task to book the Sintra train for that day.',
          {'words': 'Monday', 'date': '2027-01-18', 'time': null},
          talk: true,
        );
        expect(time.day, DateTime(2027, 1, 18));
        expect(time.minute, isNull, reason: 'a day alone, no reminder asked');
      });

      test(
        'the app\'s reading of a word the model gets wrong stays the app\'s',
        () async {
          final time = await timed('परसों शाम को दूध लाने की याद दिला देना।', {
            'words': 'परसों शाम को',
            'date': '2026-12-27',
            'time': '18:00',
          }, talk: true);
          expect(time.day, DateTime(2026, 12, 28));
          expect(time.minute, 18 * 60);
        },
      );

      test('"two days before" an event is never "in two days"', () async {
        final time = await timed(
          'Remind me two days before we fly to Lisbon to print the tickets.',
          {
            'words': 'two days before we fly to Lisbon',
            'date': '2027-01-13',
            'time': null,
          },
          talk: true,
        );
        expect(time.day, DateTime(2027, 1, 13));
      });

      test(
        'a model day on another weekday, or earlier, loses to the words',
        () async {
          final other = await timed('Remind me on Monday to book the train.', {
            'words': 'on Monday',
            'date': '2027-01-19',
            'time': null,
          }, talk: true);
          expect(other.day, DateTime(2026, 12, 28));
        },
      );

      test('typed asks stay as they are: the first Monday after today', () async {
        final typed = await timed(
          'Okay, Monday it is. Add a task to book the Sintra train for that day.',
          {'words': 'Monday', 'date': '2027-01-18', 'time': null},
          talk: false,
        );
        expect(typed.day, DateTime(2026, 12, 28));
      });
    });

    test('add_task is offered with "when"', () {
      final spec = kapyActionSpecs().firstWhere(
        (spec) => spec.name == 'add_task',
      );
      expect(spec.about, contains('"when"'));
      expect(spec.about, contains('9:00'));
    });
  });

  test('anything that deletes, shares, signs out, touches the account or '
      'shows Hidden Notes is only made ready', () async {
    final before = f.notes.allNotes.length;
    final done = await take([
      act('delete_note', {'note': 'Trip budget'}),
      act('hide_note', {'note': 'Trip budget'}),
      act('share_note', {'note': 'Trip budget'}),
      act('show_hidden_notes'),
      act('sign_out'),
      act('account', {'page': 'payment'}),
    ]);
    expect(done.done, isEmpty);
    expect(done.undo, isNull);
    expect(
      [for (final step in done.steps) step.kind],
      [
        KapyStepKind.deleteNote,
        KapyStepKind.hideNote,
        KapyStepKind.shareNote,
        KapyStepKind.showHidden,
        KapyStepKind.signOut,
        KapyStepKind.account,
      ],
    );
    expect(done.steps.first.id, f.plain);
    expect(done.steps.last.id, 'plan');
    expect(host.calls, isEmpty, reason: 'nothing is taken without a tap');
    expect(f.notes.allNotes.length, before);
    expect(f.notes.byId(f.plain)!.isTrashed, isFalse);
    expect(f.notes.byId(f.plain)!.isHidden, isFalse);
  });

  test('opening goes through the host', () async {
    final done = await take([
      act('open_note', {'note': 'Trip budget'}),
      act('open_day', {'day': '2026-11-03'}),
      act('open_recap', {'period': 'week', 'day': '2026-11-03'}),
      act('open_settings', {'setting': 'Remove background noise'}),
    ]);
    expect(host.calls, ['note:${f.plain}', 'day:11-3', 'recap:week']);
    expect(done.done, [
      'Opened “Trip budget”',
      'Opened 3 November 2026',
      'Opened the recap of the week',
    ]);
    expect(done.refused, [
      'There’s no setting called “Remove background noise”.',
    ], reason: 'the fixture has no voice settings');
  });

  test('a note it can’t find, two with one title, a Hidden note, and one '
      'outside what was attached are refused in words', () async {
    f.notes.create(body: 'Trip budget\nsecond', authored: false);
    final done = await take([
      act('pin_note', {'note': 'Taxes'}),
      act('pin_note', {'note': 'Trip budget'}),
      act('pin_note', {'note': 'Secret diary'}),
    ]);
    expect(done.done, isEmpty);
    expect(done.refused, [
      'There’s no note called “Taxes”.',
      '2 notes are called “Trip budget”. Say which day yours is on, or open '
          'it and ask there.',
      'There’s no note called “Secret diary”.',
    ]);

    final within = await take(
      [
        act('pin_note', {'note': 'Team plan'}),
      ],
      within: {f.plain},
    );
    expect(
      within.refused.single,
      contains('only act on the notes you attached'),
    );
  });

  test('an action that wasn’t offered is never taken', () async {
    final done = await take(
      [
        act('set_setting', {'setting': 'theme', 'value': 'Dusk'}),
      ],
      only: {'pin_note'},
    );
    expect(done.isEmpty, isTrue);
    expect(f.prefs.theme, isNot(AppTheme.dusk));
  });

  test('without a host nothing opens and nothing is made ready', () async {
    final done = await takeKapyActions(
      [
        act('open_note', {'note': 'Trip budget'}),
        act('sign_out'),
      ],
      library: f.library,
      offered: offered,
    );
    expect(done.steps, isEmpty);
    expect(done.refused, hasLength(2));
    expect([
      for (final spec in kapyActionSpecs(host: false)) spec.name,
    ], isNot(contains('delete_note')));
  });

  test('a missing detail is refused in plain words, naming no field', () async {
    final done = await take([
      act('rename_note', {'note': 'Trip budget'}),
      act('move_note_to_day', {'note': 'Trip budget'}),
    ]);
    expect(done.done, isEmpty);
    expect(done.refused, [
      'Kapy AI missed a detail it needed. Try asking again in other words.',
      'Kapy AI didn’t say which day.',
    ]);
  });

  test('a rewrite of most of a note that isn’t open is refused', () async {
    final done = await take([
      act('edit_note', {
        'note': 'Trip budget',
        'find': 'Trip budget\nflights = 420\nhotel = 300',
        'replace': 'x',
      }),
    ]);
    expect(
      done.refused.single,
      'That would take out most of “Trip budget”. Open the note and ask '
      'Kapy AI there, so you see the change before it’s made.',
    );
    expect(f.notes.byId(f.plain)!.body, startsWith('Trip budget'));
  });
}
