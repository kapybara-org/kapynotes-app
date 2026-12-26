import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_actions.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/task_index.dart';

import '../mcp/mcp_test_helpers.dart';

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
  void openSettings(String place, String? row) =>
      calls.add('settings:$place:$row');

  @override
  Future<void> take(KapyStep step) async => calls.add('take:${step.kind.name}');

  @override
  Future<List<String>> accountFacts() async => const [];

  @override
  Future<bool> timeTask(String noteId, String words, TaskTime time) async {
    calls.add('time:$words');
    return false;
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
  }) => takeKapyActions(
    actions,
    library: f.library,
    offered: only ?? {...offered, 'set_setting', 'open_settings'},
    host: host,
    within: within,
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
