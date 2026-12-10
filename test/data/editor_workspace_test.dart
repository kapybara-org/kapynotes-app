import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/editor_workspace.dart';
import 'package:kapy_notes/data/local_store.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'editor-workspace-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _notes = ['alpha', 'bravo', 'charlie', 'delta'];

/// Any day will do: the workspace only compares them.
const _today = 20411;

EditorWorkspace _opened(
  String first, {
  LocalStore? store,
  List<String> available = _notes,
}) => _restored(store ?? _MemoryStore(), available: available)..open(first);

/// What a restart finds: the saved tabs, on [today], and nothing else
/// opened.
EditorWorkspace _restored(
  LocalStore store, {
  int today = _today,
  List<String> available = _notes,
}) => EditorWorkspace(store)
  ..load(availableNoteIds: available)
  ..showDay(today, notes: () => const []);

/// Three panes, alpha to charlie, the last one focused.
EditorWorkspace _threeOpen({LocalStore? store}) =>
    _opened('alpha', store: store)
      ..drop('bravo', 0, PaneDropZone.right)
      ..drop('charlie', 1, PaneDropZone.right);

List<String?> _notesIn(EditorWorkspace workspace) => [
  for (final pane in workspace.panes) pane.noteId,
];

/// Each tab's notes, left to right, in the order the row shows the tabs.
List<List<String>> _tabsOf(EditorWorkspace workspace) => [
  for (final tab in workspace.tabs) tab.noteIds,
];

/// The note each tab goes by, most recently used first.
List<String?> _recent(EditorWorkspace workspace) => [
  for (final tab in workspace.recentTabs) tab.noteId,
];

/// What each tab shows, in the order the row shows the tabs: its folder, or
/// its notes left to right.
List<Object> _rowOf(EditorWorkspace workspace) => [
  for (final tab in workspace.tabs) tab.folderId ?? tab.noteIds,
];

void _expectEven(EditorWorkspace workspace) {
  for (final weight in workspace.weights) {
    expect(weight, closeTo(1 / workspace.paneCount, 1e-9));
  }
}

void main() {
  test("once, a day's row drops the tabs its pick opened on its own for notes "
      'the list keeps off the day, and keeps the ones used and the one in '
      'front (KAP-820)', () {
    final store = _MemoryStore();
    EditorWorkspace(store)
      ..load(availableNoteIds: _notes)
      ..showDay(
        _today - 1,
        notes: () => ['alpha', 'bravo'],
        front: () => 'alpha',
      )
      ..showDay(_today, notes: () => ['charlie', 'delta'], front: () => 'delta')
      ..open('charlie')
      ..open('delta');

    const offDay = {'bravo', 'charlie', 'delta'};
    final restarted = EditorWorkspace(store)..load(availableNoteIds: _notes);
    expect(restarted.dropPickedOffDay(offDay.contains), isTrue);
    expect(_tabsOf(restarted), [
      ['charlie'],
      ['delta'],
    ]);
    restarted.showDay(_today - 1, notes: () => ['alpha', 'bravo']);
    expect(_tabsOf(restarted), [
      ['alpha'],
    ]);

    // Done once, it never runs again, here or after the next restart.
    restarted
      ..showDay(
        _today + 1,
        notes: () => ['alpha', 'bravo'],
        front: () => 'alpha',
      )
      ..showDay(_today + 2, notes: () => ['delta']);
    expect(restarted.dropPickedOffDay(offDay.contains), isFalse);
    final again = EditorWorkspace(store)..load(availableNoteIds: _notes);
    expect(again.dropPickedOffDay(offDay.contains), isFalse);
    again.showDay(_today + 1, notes: () => const []);
    expect(_tabsOf(again), [
      ['alpha'],
      ['bravo'],
    ]);
  });

  test("the cleanup keeps a pick's tab that was once in front, where the "
      'person may have written in it (KAP-820)', () {
    final store = _MemoryStore();
    EditorWorkspace(store)
      ..load(availableNoteIds: _notes)
      ..showDay(_today - 1, notes: () => ['bravo', 'alpha'])
      ..activateTab(1)
      ..showDay(_today, notes: () => ['charlie']);

    final restarted = EditorWorkspace(store)..load(availableNoteIds: _notes);
    expect(restarted.dropPickedOffDay({'bravo'}.contains), isFalse);
    restarted.showDay(_today - 1, notes: () => ['bravo', 'alpha']);
    expect(_tabsOf(restarted), [
      ['bravo'],
      ['alpha'],
    ]);
  });

  test('a note opens in the focused pane, and one already open is focused', () {
    final workspace = _opened('alpha');
    expect(_notesIn(workspace), ['alpha']);

    workspace.open('bravo');
    expect(_notesIn(workspace), [
      'bravo',
    ], reason: 'a pane holds one note, so nothing piles up behind it');
    expect(_tabsOf(workspace), [
      ['alpha'],
      ['bravo'],
    ]);

    workspace.openToSide('charlie');
    expect(_notesIn(workspace), ['bravo', 'charlie']);
    expect(workspace.activePane, 1);

    expect(workspace.open('bravo'), isTrue);
    expect(_notesIn(workspace), [
      'bravo',
      'charlie',
    ], reason: 'a note is never open twice');
    expect(workspace.activePane, 0);
    expect(workspace.open('bravo'), isFalse);
  });

  test('splitting opens an empty pane beside the focused one, up to three', () {
    final workspace = _opened('alpha');
    expect(workspace.split(), isTrue);
    expect(_notesIn(workspace), ['alpha', null]);
    expect(workspace.activePane, 1);
    expect(workspace.selectedNoteId, isNull);
    expect(workspace.canSplit, isFalse, reason: 'not beside an empty pane');
    expect(workspace.split(), isFalse);

    workspace.open('bravo');
    expect(_notesIn(workspace), ['alpha', 'bravo']);
    expect(workspace.weights, [0.5, 0.5]);

    workspace
      ..activate(0)
      ..split()
      ..open('charlie');
    expect(_notesIn(workspace), ['alpha', 'charlie', 'bravo']);
    _expectEven(workspace);
    expect(workspace.canSplit, isFalse);
    expect(workspace.split(), isFalse);
  });

  test(
    'open to the side fills an empty pane, adds one, then uses a neighbour',
    () {
      final workspace = _opened('alpha')
        ..split()
        ..activate(0);

      workspace.openToSide('bravo');
      expect(_notesIn(workspace), ['alpha', 'bravo']);

      workspace.openToSide('charlie');
      expect(_notesIn(workspace), ['alpha', 'bravo', 'charlie']);
      expect(workspace.activePane, 2);

      workspace.openToSide('delta');
      expect(
        _notesIn(workspace),
        ['alpha', 'delta', 'charlie'],
        reason: 'the last pane has nothing to its right, so its left takes it',
      );
      expect(workspace.activePane, 1);
    },
  );

  group('dropping a note', () {
    test('beside a pane opens a new one there, and the row shares out', () {
      final workspace = _opened('alpha');
      expect(
        workspace.planDrop('bravo', 0, PaneDropZone.right),
        const PaneDropPlan(PaneDropAction.insert, PaneDropZone.right),
      );

      workspace.drop('bravo', 0, PaneDropZone.right);
      expect(_notesIn(workspace), ['alpha', 'bravo']);

      workspace.drop('charlie', 0, PaneDropZone.left);
      expect(_notesIn(workspace), ['charlie', 'alpha', 'bravo']);
      expect(workspace.activePane, 0);
      _expectEven(workspace);
    });

    test('with three open, an edge means the pane itself', () {
      final workspace = _threeOpen();
      expect(
        workspace.planDrop('delta', 1, PaneDropZone.left),
        const PaneDropPlan(PaneDropAction.replace, PaneDropZone.center),
      );

      workspace.drop('delta', 1, PaneDropZone.left);
      expect(_notesIn(workspace), ['alpha', 'delta', 'charlie']);
      expect(workspace.activePane, 1);
    });

    test('a note already open swaps, moves, or moves into an empty pane', () {
      final workspace = _threeOpen();

      expect(
        workspace.planDrop('charlie', 0, PaneDropZone.center)?.action,
        PaneDropAction.swap,
      );
      workspace.drop('charlie', 0, PaneDropZone.center);
      expect(_notesIn(workspace), ['charlie', 'bravo', 'alpha']);

      workspace.drop('alpha', 0, PaneDropZone.left);
      expect(_notesIn(workspace), ['alpha', 'charlie', 'bravo']);
      expect(workspace.activePane, 0);

      workspace
        ..close(2)
        ..activate(1)
        ..split();
      expect(_notesIn(workspace), ['alpha', 'charlie', null]);
      expect(
        workspace.planDrop('alpha', 2, PaneDropZone.center)?.action,
        PaneDropAction.move,
      );
      workspace.drop('alpha', 2, PaneDropZone.center);
      expect(_notesIn(workspace), ['charlie', 'alpha']);
      expect(workspace.selectedNoteId, 'alpha');
    });

    test('is refused where it would leave the panes as they are', () {
      final workspace = _opened('alpha')..drop('bravo', 0, PaneDropZone.right);

      expect(workspace.planDrop('alpha', 0, PaneDropZone.center), isNull);
      expect(workspace.planDrop('alpha', 0, PaneDropZone.right), isNull);
      expect(
        workspace.planDrop('alpha', 1, PaneDropZone.left),
        isNull,
        reason: 'it is already on the left of that pane',
      );
      expect(
        workspace.planDrop('alpha', 1, PaneDropZone.right)?.action,
        PaneDropAction.move,
      );
      expect(workspace.drop('alpha', 0, PaneDropZone.center), isFalse);
    });
  });

  test('closing a pane shares its room out and hands the focus on', () {
    final workspace = _threeOpen()..weights = [0.5, 0.3, 0.2];

    workspace.activate(1);
    expect(workspace.close(1), isTrue);
    expect(_notesIn(workspace), ['alpha', 'charlie']);
    expect(workspace.weights, [0.5, 0.5]);
    expect(workspace.selectedNoteId, 'alpha');

    workspace.close(0);
    expect(_notesIn(workspace), ['charlie']);
    expect(workspace.weights, [1.0]);
    expect(
      workspace.close(0),
      isFalse,
      reason: 'there is always a pane to write in',
    );
  });

  test(
    'a note that goes away closes its pane, and the last one closes the tab',
    () {
      final workspace = _threeOpen();

      workspace.reconcile(['alpha', 'charlie', 'delta']);
      expect(_notesIn(workspace), ['alpha', 'charlie']);
      expect(workspace.selectedNoteId, 'charlie');

      workspace.reconcile(['delta']);
      expect(workspace.tabs, isEmpty);
      expect(workspace.panes, isEmpty);
    },
  );

  test('an empty pane is left waiting when other notes change', () {
    final workspace = _opened('alpha')..split();

    workspace.reconcile(_notes);
    expect(_notesIn(workspace), ['alpha', null]);
  });

  test('panes, focus and widths survive a restart', () {
    final store = _MemoryStore();
    _threeOpen(store: store)
      ..weights = [0.2, 0.3, 0.5]
      ..activate(1);

    final restored = _restored(store);
    expect(_notesIn(restored), ['alpha', 'bravo', 'charlie']);
    expect(restored.activePane, 1);
    for (final (index, weight) in [0.2, 0.3, 0.5].indexed) {
      expect(restored.weights[index], closeTo(weight, 1e-9));
    }

    final startingElsewhere = _opened('delta', store: store);
    expect(_tabsOf(startingElsewhere), [
      ['alpha', 'bravo', 'charlie'],
      ['delta'],
    ], reason: 'the launch note opens in a tab of its own');
    expect(startingElsewhere.selectedNoteId, 'delta');
  });

  test('a restart drops empty panes and notes that are gone', () {
    final store = _MemoryStore();
    _threeOpen(store: store)
      ..close(2)
      ..activate(0)
      ..split();

    final restored = _restored(store, available: ['alpha', 'charlie']);
    expect(_notesIn(restored), ['alpha']);
    expect(restored.weights, [1.0]);
  });
  group('tabs', () {
    test(
      'a note opens in a new tab behind the one in front, and only once',
      () {
        final workspace = _opened('alpha');
        expect(workspace.openInNewTab('bravo'), isTrue);
        expect(_tabsOf(workspace), [
          ['alpha'],
          ['bravo'],
        ]);
        expect(workspace.selectedNoteId, 'alpha');
        expect(workspace.openInNewTab('bravo'), isFalse);
        expect(workspace.openInNewTab('alpha'), isFalse);

        expect(workspace.open('bravo'), isTrue);
        expect(
          workspace.frontTabIndex,
          1,
          reason: 'a note open in another tab comes forward there',
        );
        expect(_tabsOf(workspace), [
          ['alpha'],
          ['bravo'],
        ]);
      },
    );

    test('opening a note with no tab makes a new tab right after the one in '
        'front and brings it forward', () {
      final workspace = _opened('alpha')
        ..openInNewTab('bravo')
        ..open('charlie');
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
        ['bravo'],
      ]);
      expect(workspace.frontTabIndex, 1);
      expect(workspace.selectedNoteId, 'charlie');
    });

    test('opening a note that has a tab only brings that tab forward', () {
      final workspace = _opened('alpha')
        ..openInNewTab('bravo')
        ..open('charlie')
        ..open('bravo');
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
        ['bravo'],
      ]);
      expect(workspace.frontTabIndex, 2);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('opening a note fills the empty pane the front tab waits with, '
        'instead of making a tab', () {
      final workspace = _opened('alpha')
        ..openInNewTab('bravo')
        ..split()
        ..open('charlie');
      expect(_tabsOf(workspace), [
        ['alpha', 'charlie'],
        ['bravo'],
      ]);
      expect(workspace.frontTabIndex, 0);
      expect(workspace.selectedNoteId, 'charlie');
    });

    test('Back and Forward walk the notes in the order they were shown', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..open('charlie');

      expect(workspace.back(), isTrue);
      expect(workspace.selectedNoteId, 'bravo');
      expect(
        workspace.frontTabIndex,
        1,
        reason: 'a note with a tab is shown in it',
      );

      expect(workspace.back(), isTrue);
      expect(workspace.selectedNoteId, 'alpha');
      expect(workspace.frontTabIndex, 0);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
        ['charlie'],
      ]);
      expect(workspace.canGoBack, isFalse);

      expect(workspace.forward(), isTrue);
      expect(workspace.selectedNoteId, 'bravo');

      workspace.open('delta');
      expect(
        workspace.canGoForward,
        isFalse,
        reason: 'opening a note ends the walk where it stood',
      );
      expect(workspace.back(), isTrue);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('a copy kept of a shared note takes its pane, tab and place in '
        'Back, and nothing else moves', () {
      final store = _MemoryStore();
      final workspace = _opened('alpha', store: store)
        ..open('bravo')
        ..open('charlie')
        ..activateTab(1);

      expect(workspace.replace('bravo', 'delta'), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['delta'],
        ['charlie'],
      ]);
      expect(workspace.selectedNoteId, 'delta');
      expect(workspace.back(), isTrue);
      expect(workspace.selectedNoteId, 'charlie');
      expect(workspace.replace('bravo', 'delta'), isFalse);
      expect(workspace.replace('alpha', 'charlie'), isFalse);
      expect(_tabsOf(_restored(store)), _tabsOf(workspace));
    });

    group('a note put back where it was', () {
      const left = ['alpha', 'charlie', 'delta'];

      test('as a tab of its own, in its old place', () {
        final workspace = _opened('alpha')
          ..open('bravo')
          ..open('charlie')
          ..activateTab(1);
        final place = workspace.placeOf('bravo')!;
        workspace.reconcile(left);
        expect(_tabsOf(workspace), [
          ['alpha'],
          ['charlie'],
        ]);

        expect(workspace.restore('bravo', place), isTrue);
        expect(_tabsOf(workspace), [
          ['alpha'],
          ['bravo'],
          ['charlie'],
        ]);
        expect(workspace.frontTabIndex, 1);
        expect(workspace.restore('bravo', place), isFalse);
      });

      test('pinned, as it was', () {
        final workspace = _opened('alpha')
          ..open('bravo')
          ..open('charlie');
        workspace.pin(1, pin: true);
        final place = workspace.placeOf('bravo')!;
        workspace.reconcile(left);

        workspace.restore('bravo', place);
        expect(_tabsOf(workspace), [
          ['bravo'],
          ['alpha'],
          ['charlie'],
        ]);
        expect(workspace.tabs.first.pinned, isTrue);
        expect(workspace.selectedNoteId, 'bravo');
      });

      test('back in its pane of a split still open', () {
        final workspace = _opened('alpha')
          ..drop('bravo', 0, PaneDropZone.right)
          ..open('charlie');
        final place = workspace.placeOf('bravo')!;
        workspace.reconcile(left);
        expect(_tabsOf(workspace), [
          ['alpha'],
          ['charlie'],
        ]);

        workspace.restore('bravo', place);
        expect(_tabsOf(workspace), [
          ['alpha', 'bravo'],
          ['charlie'],
        ]);
        expect(workspace.frontTabIndex, 0);
        expect(workspace.selectedNoteId, 'bravo');
      });
    });

    test('closing the tab in front shows its right neighbour, not the tab '
        'used before', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..open('charlie')
        ..activateTab(0)
        ..activateTab(1);

      expect(workspace.closeTab(1), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');

      expect(workspace.closeTab(0), isTrue);
      expect(
        workspace.selectedNoteId,
        'charlie',
        reason: 'a tab behind closes without moving anything',
      );

      expect(workspace.closeTab(0), isTrue);
      expect(workspace.tabs, isEmpty);
      expect(workspace.panes, isEmpty);
      expect(workspace.selectedNoteId, isNull);
      expect(workspace.recentlyClosed, [
        ['charlie'],
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.closeTab(0), isFalse);
    });

    test('closing the last tab in front shows its left neighbour', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..open('charlie');
      expect(workspace.frontTabIndex, 2);

      workspace.closeTab(2);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.frontTabIndex, 1);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test(
      'closing the only tab leaves none, and nothing opens in its place',
      () {
        final store = _MemoryStore();
        final workspace = _opened('alpha', store: store)..closeTab(0);
        expect(workspace.tabs, isEmpty);
        expect(workspace.selectedNoteId, isNull);
        expect(workspace.reconcile(_notes), isFalse);
        expect(workspace.tabs, isEmpty);

        final restored = _restored(store);
        expect(restored.tabs, isEmpty);
        expect(restored.selectedNoteId, isNull);
      },
    );

    test('closed tabs reopen, the last first, side by side as they were', () {
      final workspace = _opened('alpha')
        ..openToSide('bravo')
        ..openInNewTab('charlie')
        ..closeTab(0);
      expect(workspace.recentlyClosed, [
        ['alpha', 'bravo'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');

      expect(workspace.reopen(), isTrue);
      expect(workspace.selectedNoteId, 'alpha');
      expect(_notesIn(workspace), ['alpha', 'bravo']);
      expect(_tabsOf(workspace), [
        ['alpha', 'bravo'],
        ['charlie'],
      ]);
      expect(workspace.reopen(), isFalse);
    });

    test('a tab closed without being remembered never comes back, and '
        'reopen brings the tab closed before it, or nothing (KAP-497)', () {
      final workspace = _opened('alpha')
        ..openInNewTab('bravo')
        ..openInNewTab('blank')
        ..closeTab(2);

      expect(workspace.closeTab(1, remember: false), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
      ]);
      expect(workspace.recentlyClosed, [
        ['bravo'],
      ]);
      expect(workspace.reopen(), isTrue);
      expect(workspace.selectedNoteId, 'bravo');

      workspace.openInNewTab('blank');
      expect(workspace.closeTab(2, remember: false), isTrue);
      expect(workspace.canReopen, isFalse);
      expect(workspace.reopen(), isFalse);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
    });

    test('closed tabs come back newest first, each to its place on the row, '
        'after a restart too', () {
      final store = _MemoryStore();
      final workspace = _opened('alpha', store: store)
        ..open('bravo')
        ..open('charlie')
        ..open('delta')
        ..closeTab(2)
        ..closeTab(0);
      expect(_tabsOf(workspace), [
        ['bravo'],
        ['delta'],
      ]);

      final restored = _restored(store);
      expect(restored.reopen(), isTrue);
      expect(restored.selectedNoteId, 'alpha');
      expect(_tabsOf(restored), [
        ['alpha'],
        ['bravo'],
        ['delta'],
      ]);
      expect(restored.reopen(), isTrue);
      expect(restored.selectedNoteId, 'charlie');
      expect(_tabsOf(restored), [
        ['alpha'],
        ['bravo'],
        ['charlie'],
        ['delta'],
      ]);
      expect(restored.reopen(), isFalse);
    });

    test('a closed tab saved without its place comes back right after the '
        'tab in front', () {
      final store = _MemoryStore()
        ..data[EditorWorkspace.storeKey] = {
          'tabs': [
            {
              'panes': ['alpha'],
            },
            {
              'panes': ['bravo'],
            },
          ],
          'closed': [
            ['charlie'],
            ['delta'],
          ],
          'closedAt': ['first', -1],
          'day': _today,
        };
      final restored = _restored(store);
      expect(restored.reopen(), isTrue);
      expect(restored.reopen(), isTrue);
      expect(_tabsOf(restored), [
        ['alpha'],
        ['charlie'],
        ['delta'],
        ['bravo'],
      ]);
    });

    test('a closed note opened again is no longer among the closed ones', () {
      final workspace = _opened('alpha')
        ..openInNewTab('bravo')
        ..closeTab(1);
      expect(workspace.recentlyClosed, [
        ['bravo'],
      ]);

      workspace.openInNewTab('bravo');
      expect(workspace.recentlyClosed, isEmpty);
      expect(workspace.reopen(), isFalse);
    });

    test(
      'Close other tabs keeps the last twenty, most recently used first',
      () {
        final ids = [for (var index = 0; index < 25; index++) 'note-$index'];
        final workspace = _opened(ids.first, available: ids);
        for (final id in ids.skip(1)) {
          workspace.open(id);
        }

        workspace.closeOthers(workspace.frontTabIndex);
        expect(_tabsOf(workspace), [
          [ids.last],
        ]);
        expect(
          workspace.recentlyClosed,
          hasLength(EditorWorkspace.closedLimit),
        );
        expect(workspace.recentlyClosed.first, [ids[23]]);
        expect(workspace.recentlyClosed.last, [ids[4]]);
      },
    );

    test('notes open to the side share one tab, which keeps them', () {
      final workspace = _opened('alpha')..openToSide('bravo');
      expect(_tabsOf(workspace), [
        ['alpha', 'bravo'],
      ]);

      workspace
        ..openInNewTab('charlie')
        ..activateTab(1);
      expect(_notesIn(workspace), ['charlie']);

      workspace.activateTab(0);
      expect(_notesIn(workspace), ['alpha', 'bravo']);
      expect(workspace.activePane, 1);
    });

    test('a note moves beside the one in front from the tab it was in', () {
      final workspace = _opened('alpha')
        ..openInNewTab('bravo')
        ..openToSide('bravo');
      expect(_tabsOf(workspace), [
        ['alpha', 'bravo'],
      ], reason: 'a tab left with nothing closes');
      expect(workspace.recentlyClosed, isEmpty);
    });

    test('closing the pane of a tab\'s last note closes the tab', () {
      final workspace = _opened('alpha')
        ..openInNewTab('bravo')
        ..split();

      expect(workspace.close(0), isTrue);
      expect(_tabsOf(workspace), [
        ['bravo'],
      ]);
      expect(workspace.recentlyClosed, [
        ['alpha'],
      ]);
    });

    test('notes that go away leave the tabs, the closed ones and Back', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..openToSide('charlie')
        ..openInNewTab('delta')
        ..closeTab(2);
      expect(workspace.recentlyClosed, [
        ['delta'],
      ]);

      workspace.reconcile(['alpha', 'bravo']);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.recentlyClosed, isEmpty);
      expect(workspace.back(), isTrue);
      expect(workspace.selectedNoteId, 'alpha');
    });

    test('a note that goes away closes its tab and shows the one beside it, '
        'and nothing opens in its place', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..open('charlie')
        ..activateTab(1);

      expect(workspace.reconcile(['alpha', 'charlie']), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');

      expect(workspace.reconcile(['alpha']), isTrue);
      expect(workspace.selectedNoteId, 'alpha');

      expect(workspace.reconcile(const <String>[]), isTrue);
      expect(workspace.tabs, isEmpty);
      expect(workspace.selectedNoteId, isNull);
      expect(workspace.reconcile(_notes), isFalse);
      expect(workspace.tabs, isEmpty, reason: 'no fallback note opens');
    });

    test('the last tab of a gone note hands the front to its left', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..open('charlie');

      workspace.reconcile(['alpha', 'bravo']);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('tabs, their panes and the closed ones survive a restart', () {
      final store = _MemoryStore();
      _opened('alpha', store: store)
        ..openToSide('bravo')
        ..open('charlie')
        ..open('delta')
        ..closeTab(2)
        ..activateTab(1);

      final restored = _restored(store);
      expect(_tabsOf(restored), [
        ['alpha', 'bravo'],
        ['charlie'],
      ]);
      expect(restored.selectedNoteId, 'charlie');
      expect(_recent(restored), ['charlie', 'bravo']);
      expect(restored.recentlyClosed, [
        ['delta'],
      ]);

      restored.activateTab(0);
      expect(restored.activePane, 1);
    });

    test('a file from before tabs is one tab, for today', () {
      final store = _MemoryStore()
        ..data[EditorWorkspace.storeKey] = {
          'panes': ['bravo', 'alpha'],
          'weights': [0.5, 0.5],
          'active': 'alpha',
        };

      final restored = _restored(store);
      expect(_tabsOf(restored), [
        ['bravo', 'alpha'],
      ]);
      expect(restored.selectedNoteId, 'alpha');
      expect(restored.shownDay, _today);
    });
  });

  group('new things', () {
    test('with front, a new note or folder takes a tab right after the one '
        'in front and comes forward, and the tab that was in front stays '
        'open', () {
      final workspace = _opened('alpha');
      expect(workspace.openInNewTab('bravo', front: true), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.frontTabIndex, 1);
      expect(workspace.selectedNoteId, 'bravo');

      expect(workspace.openFolderInNewTab('work', front: true), isTrue);
      expect(workspace.tabs, hasLength(3));
      expect(workspace.frontTabIndex, 2);
      expect(workspace.frontTab!.folderId, 'work');
      expect(workspace.tabOf('alpha'), 0);
      expect(workspace.tabOf('bravo'), 1);

      expect(workspace.openInNewTab('bravo', front: true), isFalse);
      expect(workspace.openFolderInNewTab('work', front: true), isFalse);
      expect(workspace.tabs, hasLength(3));
    });

    test('with no tab open, a new note opens the first one', () {
      final workspace = EditorWorkspace(_MemoryStore());
      expect(workspace.openInNewTab('alpha', front: true), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
      ]);
      expect(workspace.selectedNoteId, 'alpha');
    });
  });

  group('pinned tabs', () {
    /// alpha to delta in that order, the last one in front.
    EditorWorkspace fourTabs({LocalStore? store}) =>
        _opened('alpha', store: store)
          ..open('bravo')
          ..open('charlie')
          ..open('delta');

    test('a new tab never goes before the pinned ones', () {
      final workspace = fourTabs()
        ..pin(0, pin: true)
        ..pin(1, pin: true)
        ..activateTab(0)
        ..open('note-x');
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
        ['note-x'],
        ['charlie'],
        ['delta'],
      ]);

      workspace
        ..activateTab(1)
        ..openInNewTab('note-y');
      expect(workspace.tabs[2].noteIds, ['note-y']);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('pinning moves the tab to the end of the pinned ones, and unpinning '
        'to the start of the rest, with the tab in front staying in front', () {
      final workspace = fourTabs();
      expect(workspace.pin(2, pin: true), isTrue);
      expect(_tabsOf(workspace), [
        ['charlie'],
        ['alpha'],
        ['bravo'],
        ['delta'],
      ]);
      expect(workspace.pinnedCount, 1);
      expect(workspace.selectedNoteId, 'delta');
      expect(workspace.frontTabIndex, 3);

      expect(workspace.pin(3, pin: true), isTrue);
      expect(_tabsOf(workspace), [
        ['charlie'],
        ['delta'],
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.pinnedCount, 2);
      expect(workspace.selectedNoteId, 'delta');
      expect(workspace.frontTabIndex, 1);
      expect(workspace.tabs[1].pinned, isTrue);
      expect(workspace.pin(1, pin: true), isFalse);

      expect(workspace.pin(0, pin: false), isTrue);
      expect(_tabsOf(workspace), [
        ['delta'],
        ['charlie'],
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.pinnedCount, 1);
      expect(workspace.tabs[1].pinned, isFalse);
      expect(workspace.selectedNoteId, 'delta');
      expect(workspace.frontTabIndex, 0);
      expect(workspace.pin(1, pin: false), isFalse);
    });

    test('pins and their place first on the row survive a restart', () {
      final store = _MemoryStore();
      fourTabs(store: store)
        ..pin(2, pin: true)
        ..pin(1, pin: true);

      final saved = store.data[EditorWorkspace.storeKey] as Map;
      expect((saved['tabs'] as List).first, containsPair('pinned', true));

      final restored = _restored(store);
      expect(_tabsOf(restored), [
        ['charlie'],
        ['alpha'],
        ['bravo'],
        ['delta'],
      ]);
      expect(restored.pinnedCount, 2);
      expect(restored.tabs.map((tab) => tab.pinned), [
        true,
        true,
        false,
        false,
      ]);
      expect(restored.selectedNoteId, 'delta');
    });

    test('a saved file with a pinned tab after the others still shows the '
        'pinned one first', () {
      final store = _MemoryStore()
        ..data[EditorWorkspace.storeKey] = {
          'tabs': [
            {
              'panes': ['alpha'],
            },
            {
              'panes': ['bravo'],
              'pinned': true,
            },
          ],
          'tab': 0,
        };
      final restored = _restored(store);
      expect(_tabsOf(restored), [
        ['bravo'],
        ['alpha'],
      ]);
      expect(restored.selectedNoteId, 'alpha');
      expect(restored.frontTabIndex, 1);
    });

    test('moving a tab stays within its group', () {
      final workspace = fourTabs()
        ..pin(0, pin: true)
        ..pin(1, pin: true);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
        ['charlie'],
        ['delta'],
      ]);

      expect(workspace.moveTab(0, 3), isTrue);
      expect(_tabsOf(workspace), [
        ['bravo'],
        ['alpha'],
        ['charlie'],
        ['delta'],
      ], reason: 'a pinned tab goes no further than the last pinned place');

      expect(workspace.moveTab(3, 0), isTrue);
      expect(_tabsOf(workspace), [
        ['bravo'],
        ['alpha'],
        ['delta'],
        ['charlie'],
      ], reason: 'another tab goes no further than the first unpinned place');

      expect(
        workspace.moveTab(2, 0),
        isFalse,
        reason: 'it is already first among the rest',
      );
      expect(workspace.pinnedCount, 2);
      expect(workspace.selectedNoteId, 'delta');
      expect(workspace.frontTab!.noteIds, ['delta']);
      expect(workspace.moveTab(9, 0), isFalse);
    });
  });

  group('walking the list', () {
    test('uses one tab after the one it began on while it walks', () {
      final workspace = _opened('alpha')
        ..openInNewTab('delta')
        ..walk('bravo', begins: true);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');

      workspace.walk('charlie', begins: false);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
        ['delta'],
      ]);
      expect(workspace.frontTabIndex, 1);
    });

    test('starts a fresh tab when it begins again, leaving the last one '
        'where it stopped', () {
      final workspace = _opened('alpha')
        ..walk('bravo', begins: true)
        ..walk('charlie', begins: false)
        ..walk('delta', begins: true);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
        ['delta'],
      ]);
      expect(workspace.frontTabIndex, 2);
    });

    test('goes to the tab a note already has, and keeps its own tab for '
        'the notes after', () {
      final workspace = _opened('alpha')
        ..openInNewTab('delta')
        ..walk('bravo', begins: true)
        ..walk('delta', begins: false);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'delta');
      expect(workspace.frontTabIndex, 2);

      workspace.walk('charlie', begins: false);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');
    });
  });

  group('each day', () {
    Iterable<String> Function() notes(List<String> ids) =>
        () => ids;

    test('a day picked whose row was left with no tab opens its notes again, '
        'and keeps what it closed', () {
      final workspace = _opened('alpha')
        ..showDay(_today + 1, notes: notes(['charlie', 'delta']))
        ..closeTab(1)
        ..closeTab(0);
      expect(workspace.tabs, isEmpty);
      expect(workspace.selectedNoteId, isNull);

      workspace.showDay(_today, notes: notes(['alpha']));
      expect(
        workspace.showDay(_today + 1, notes: notes(['charlie', 'delta'])),
        isTrue,
      );
      expect(_tabsOf(workspace), [
        ['charlie'],
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');
      expect(workspace.canReopen, isTrue);
    });

    test('the day shown, picked again with no tab of its own, opens its '
        'notes; with one, or for a note, nothing moves', () {
      final workspace = _opened('alpha')..closeTab(0);
      expect(workspace.tabs, isEmpty);

      expect(workspace.showDay(_today), isFalse, reason: "a note's day");
      expect(workspace.tabs, isEmpty);
      expect(
        workspace.showDay(_today, notes: notes(['alpha', 'bravo'])),
        isTrue,
      );
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.selectedNoteId, 'alpha');

      workspace.closeTab(0);
      expect(
        workspace.showDay(_today, notes: () => fail('asked')),
        isFalse,
        reason: 'bravo is still open on the day',
      );
      expect(_tabsOf(workspace), [
        ['bravo'],
      ]);
    });

    test('a pinned tab alone leaves the row empty, and the day picked opens '
        'its notes after it', () {
      final workspace = _opened('alpha')..pin(0, pin: true);
      workspace.showDay(_today + 1, notes: notes(const []));
      expect(_tabsOf(workspace), [
        ['alpha'],
      ]);
      workspace.showDay(_today, notes: notes(['bravo']));
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('a day picked puts the note it names in front, the tabs keeping '
        'their order, or the first where that one did not open', () {
      final workspace = _opened('alpha')
        ..showDay(
          _today + 1,
          notes: notes(['bravo', 'charlie', 'delta']),
          front: () => 'charlie',
        );
      expect(_tabsOf(workspace), [
        ['bravo'],
        ['charlie'],
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');

      workspace
        ..closeTab(2)
        ..closeTab(1)
        ..closeTab(0)
        ..showDay(_today + 1, notes: notes(['bravo']), front: () => 'echo');
      expect(_tabsOf(workspace), [
        ['bravo'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test("a note's day opens no other note on its first visit", () {
      final workspace = _opened('alpha');
      expect(workspace.showDay(_today + 1), isTrue);
      expect(workspace.tabs, isEmpty);
      workspace.open('charlie');
      expect(_tabsOf(workspace), [
        ['charlie'],
      ]);
    });

    test("a note's day leaves behind the tabs only its pick opened, after a "
        'restart too, and keeps the ones the person used', () {
      final store = _MemoryStore();
      final workspace = _opened('alpha', store: store)
        ..showDay(_today + 1, notes: notes(['bravo', 'charlie', 'delta']))
        ..activateTab(1)
        ..showDay(_today, notes: () => fail('asked'));

      final restored = _restored(store);
      for (final days in [workspace, restored]) {
        days
          ..showDay(_today + 1)
          ..open('delta');
        expect(_tabsOf(days), [
          ['charlie'],
          ['delta'],
        ]);
        expect(days.selectedNoteId, 'delta');
      }
    });

    test('a day picked brings back its row whole, the tabs its pick opened '
        'among them', () {
      final workspace = _opened('alpha')
        ..showDay(_today + 1, notes: notes(['bravo', 'charlie']))
        ..showDay(_today, notes: () => fail('asked'))
        ..showDay(_today + 1, notes: () => fail('asked'));
      expect(_tabsOf(workspace), [
        ['bravo'],
        ['charlie'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('a tab its pick opened is kept once pinned or moved', () {
      final workspace = _opened('alpha')
        ..showDay(_today + 1, notes: notes(['bravo', 'charlie', 'delta']))
        ..pin(2, pin: true)
        ..moveTab(2, 1)
        ..showDay(_today, notes: () => fail('asked'))
        ..showDay(_today + 1);
      expect(_tabsOf(workspace), [
        ['delta'],
        ['charlie'],
      ]);
    });

    test('opens its notes, earliest first, the first in front, on its first '
        'visit, and comes back as it was left', () {
      final store = _MemoryStore();
      final workspace = _opened('alpha', store: store)..open('bravo');
      expect(workspace.shownDay, _today);

      expect(
        workspace.showDay(_today + 1, notes: notes(['charlie', 'delta'])),
        isTrue,
      );
      expect(workspace.shownDay, _today + 1);
      expect(_tabsOf(workspace), [
        ['charlie'],
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');
      workspace
        ..activateTab(1)
        ..closeTab(0);
      expect(workspace.canReopen, isTrue);

      expect(workspace.showDay(_today, notes: notes(['charlie'])), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');
      expect(workspace.canReopen, isFalse, reason: 'closed on another day');
      expect(workspace.canGoBack, isTrue);
      expect(workspace.backNoteId, 'alpha');

      workspace.showDay(_today + 1, notes: () => fail('asked again'));
      expect(_tabsOf(workspace), [
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'delta');
      expect(workspace.canReopen, isTrue);

      final restored = _restored(store, today: _today + 1);
      expect(_tabsOf(restored), [
        ['delta'],
      ]);
      restored.showDay(_today, notes: () => fail('asked again'));
      expect(_tabsOf(restored), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(restored.selectedNoteId, 'bravo');
    });

    test('a new day since the last start is told once, and survives a '
        'restart', () {
      final store = _MemoryStore();
      final workspace = _opened('alpha', store: store);
      expect(workspace.startDay(_today), isTrue);
      expect(workspace.startDay(_today), isFalse);
      expect(_restored(store).startDay(_today), isFalse);
      expect(_restored(store).startDay(_today + 1), isTrue);
    });

    test('the day shown already changes nothing', () {
      final workspace = _opened('alpha')..open('bravo');
      expect(workspace.showDay(_today, notes: () => fail('asked')), isFalse);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('a day with no notes starts with no tabs and none in front', () {
      final workspace = _opened('alpha');
      expect(workspace.showDay(_today + 3, notes: notes(const [])), isTrue);
      expect(workspace.tabs, isEmpty);
      expect(workspace.frontTab, isNull);
      expect(workspace.selectedNoteId, isNull);
      expect(workspace.openNoteIds, isEmpty);

      workspace.open('delta');
      expect(_tabsOf(workspace), [
        ['delta'],
      ]);
      workspace.showDay(_today, notes: () => fail('asked'));
      expect(_tabsOf(workspace), [
        ['alpha'],
      ]);
    });

    test('opens no more than its share of tabs', () {
      final ids = [for (var i = 0; i < 20; i++) 'note$i'];
      final workspace = _restored(_MemoryStore(), available: ids)
        ..showDay(_today + 1, notes: () => ids);
      expect(workspace.tabs, hasLength(EditorWorkspace.dayTabLimit));
      expect(workspace.selectedNoteId, 'note0');
    });

    test(
      'pinned tabs show first on every day, and a day can be left on one',
      () {
        final store = _MemoryStore();
        final workspace = _opened('alpha', store: store)
          ..open('bravo')
          ..pin(1, pin: true);
        expect(_tabsOf(workspace), [
          ['bravo'],
          ['alpha'],
        ]);

        workspace.showDay(_today + 1, notes: notes(['charlie']));
        expect(_tabsOf(workspace), [
          ['bravo'],
          ['charlie'],
        ]);
        expect(workspace.selectedNoteId, 'charlie');
        expect(workspace.pinnedCount, 1);
        workspace.activateTab(0);

        workspace.showDay(_today, notes: () => fail('asked'));
        expect(_tabsOf(workspace), [
          ['bravo'],
          ['alpha'],
        ]);
        workspace.showDay(_today + 1, notes: () => fail('asked'));
        expect(workspace.selectedNoteId, 'bravo');

        final restored = _restored(store);
        restored.showDay(_today + 1, notes: () => fail('asked'));
        expect(_tabsOf(restored), [
          ['bravo'],
          ['charlie'],
        ]);
        expect(restored.selectedNoteId, 'bravo');
      },
    );

    test('a day left on a pinned tab that was unpinned on another day comes '
        'back with the tab beside it in front, never its empty page', () {
      final store = _MemoryStore();
      final workspace = _opened('alpha', store: store)
        ..open('bravo')
        ..pin(1, pin: true)
        ..showDay(_today + 1, notes: notes(['charlie', 'delta']))
        ..activateTab(0)
        ..showDay(_today, notes: () => fail('asked'))
        ..pin(0, pin: false);
      expect(workspace.pinnedCount, 0);

      final restored = _restored(store);
      workspace.showDay(_today + 1, notes: () => fail('asked'));
      expect(_tabsOf(workspace), [
        ['charlie'],
        ['delta'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');

      restored.showDay(_today + 1, notes: () => fail('asked'));
      expect(restored.selectedNoteId, 'charlie');
    });

    test('a note is open on one day at most', () {
      final workspace = _opened('alpha')..open('bravo');
      workspace.showDay(_today + 1, notes: notes(['charlie']));
      workspace.open('bravo');
      expect(_tabsOf(workspace), [
        ['charlie'],
        ['bravo'],
      ]);
      workspace.showDay(_today, notes: () => fail('asked'));
      expect(_tabsOf(workspace), [
        ['alpha'],
      ]);

      workspace.showDay(_today + 2, notes: notes(['alpha', 'delta']));
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['delta'],
      ]);
      workspace.showDay(_today);
      expect(workspace.tabs, isEmpty);
      expect(workspace.selectedNoteId, isNull);
    });

    test('a note deleted leaves the days not shown too', () {
      final store = _MemoryStore();
      final workspace = _opened('alpha', store: store)
        ..openToSide('bravo')
        ..showDay(_today + 1, notes: notes(['charlie']));
      expect(workspace.reconcile(['charlie', 'bravo']), isTrue);
      workspace.showDay(_today, notes: () => fail('asked'));
      expect(_tabsOf(workspace), [
        ['bravo'],
      ]);
      expect(_restored(store).selectedNoteId, 'bravo');
    });

    test('a folder deleted leaves the days not shown too', () {
      final workspace = _opened('alpha')
        ..openFolder('work')
        ..showDay(_today + 1, notes: notes(['charlie']));
      expect(workspace.reconcileFolders((id) => id != 'work'), isTrue);
      workspace.showDay(_today, notes: () => fail('asked'));
      expect(_rowOf(workspace), [
        ['alpha'],
      ]);
    });

    test('keeps the rows of the days shown last', () {
      final workspace = _opened('alpha');
      for (var day = 1; day <= EditorWorkspace.dayRowLimit + 1; day++) {
        workspace.showDay(_today + day, notes: notes(const []));
      }
      workspace.showDay(_today, notes: notes(['bravo']));
      expect(_tabsOf(workspace), [
        ['bravo'],
      ], reason: 'shown longest ago, so its row went');
    });
  });

  group('starting up', () {
    test('a file saved before each day had its row is the row of the day it '
        'was saved on', () {
      final store = _MemoryStore()
        ..data[EditorWorkspace.storeKey] = {
          'tabs': [
            {
              'panes': ['alpha'],
            },
          ],
          'tab': 0,
          'day': _today - 1,
        };

      final restored = _restored(store);
      expect(restored.tabs, isEmpty);
      restored.showDay(_today - 1, notes: () => fail('asked'));
      expect(_tabsOf(restored), [
        ['alpha'],
      ]);
    });

    test('a file saved while a day\'s notes were the tabs gets the tabs put '
        'aside after the current ones, with nothing lost', () {
      final store = _MemoryStore()
        ..data[EditorWorkspace.storeKey] = {
          'tabs': [
            {
              'panes': ['delta'],
            },
          ],
          'kept': {
            'tabs': [
              {
                'panes': ['alpha', 'bravo'],
              },
              {
                'panes': ['delta'],
              },
              {
                'panes': ['gone'],
              },
              {
                'panes': ['charlie'],
              },
            ],
          },
          'day': _today,
        };

      final restored = _restored(store);
      expect(_tabsOf(restored), [
        ['delta'],
        ['alpha', 'bravo'],
        ['charlie'],
      ]);
      expect(restored.selectedNoteId, 'delta');
      expect(restored.frontTabIndex, 0);
    });

    test('a pinned tab put aside stays first', () {
      final store = _MemoryStore()
        ..data[EditorWorkspace.storeKey] = {
          'tabs': [
            {
              'panes': ['delta'],
            },
          ],
          'kept': {
            'tabs': [
              {
                'panes': ['alpha'],
                'pinned': true,
              },
              {
                'panes': ['bravo'],
              },
            ],
          },
        };

      final restored = _restored(store);
      expect(_tabsOf(restored), [
        ['alpha'],
        ['delta'],
        ['bravo'],
      ]);
      expect(restored.selectedNoteId, 'delta');
      expect(restored.frontTabIndex, 1);
    });
  });

  group('reopening', () {
    test('puts a closed tab back in its place on the row, in front', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..open('charlie')
        ..activateTab(1)
        ..closeTab(1);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['charlie'],
      ]);
      expect(workspace.selectedNoteId, 'charlie');

      expect(workspace.reopen(), isTrue);
      expect(_tabsOf(workspace), [
        ['alpha'],
        ['bravo'],
        ['charlie'],
      ]);
      expect(workspace.frontTabIndex, 1);
      expect(workspace.selectedNoteId, 'bravo');
    });

    test('never puts a closed tab before the pinned ones', () {
      final workspace = _opened('alpha')
        ..open('bravo')
        ..open('charlie')
        ..closeTab(0)
        ..pin(0, pin: true);

      expect(workspace.reopen(), isTrue);
      expect(_tabsOf(workspace), [
        ['bravo'],
        ['alpha'],
        ['charlie'],
      ]);
    });
  });

  group('folders', () {
    test('a folder opens in a tab of its own, never in place of a note, and '
        'a note opens in a tab after it', () {
      final workspace = _opened('alpha');
      expect(workspace.openFolder('work'), isTrue);
      expect(_rowOf(workspace), [
        ['alpha'],
        'work',
      ]);
      expect(workspace.frontTabIndex, 1);
      expect(workspace.selectedNoteId, isNull);
      expect(workspace.openNoteIds, isEmpty);
      expect(workspace.tabbedNoteIds, {'alpha'});
      expect(workspace.canSplit, isFalse);
      expect(workspace.openFolder('work'), isFalse);

      expect(workspace.open('bravo'), isTrue);
      expect(_rowOf(workspace), [
        ['alpha'],
        'work',
        ['bravo'],
      ]);
      expect(workspace.frontTabIndex, 2);
    });

    test('notes side by side keep their tab, and a folder comes forward where '
        'it is open', () {
      final workspace = _opened('alpha')..openToSide('bravo');
      expect(workspace.openFolder('work'), isTrue);
      expect(_rowOf(workspace), [
        ['alpha', 'bravo'],
        'work',
      ]);
      expect(workspace.frontTabIndex, 1);

      workspace.activateTab(0);
      expect(workspace.openFolder('work'), isTrue);
      expect(workspace.frontTabIndex, 1);
      expect(workspace.tabs, hasLength(2));
    });

    test('a folder opens in a new tab behind the one in front, once', () {
      final workspace = _opened('alpha');
      expect(workspace.openFolderInNewTab('work'), isTrue);
      expect(_rowOf(workspace), [
        ['alpha'],
        'work',
      ]);
      expect(workspace.selectedNoteId, 'alpha');
      expect(workspace.folderTabOf('work'), 1);
      expect(workspace.openFolderInNewTab('work'), isFalse);
    });

    test('a folder opens in a tab of its own when no tab is open', () {
      final workspace = _restored(_MemoryStore(), available: const []);
      expect(workspace.openFolder('work'), isTrue);
      expect(_rowOf(workspace), ['work']);
    });

    test('a note opened to the side of a folder opens in a tab after it', () {
      final workspace = _opened('alpha')..openFolder('work');
      expect(workspace.openToSide('bravo'), isTrue);
      expect(_rowOf(workspace), [
        ['alpha'],
        'work',
        ['bravo'],
      ]);
      expect(workspace.paneCount, 1);
    });

    test('Back and Forward walk through folders too', () {
      final workspace = _opened('alpha')
        ..openFolder('work')
        ..open('bravo');
      expect(workspace.backNoteId, isNull, reason: 'Back shows a folder');

      expect(workspace.back(), isTrue);
      expect(workspace.frontTab!.folderId, 'work');
      expect(workspace.backNoteId, 'alpha');
      expect(workspace.forwardNoteId, 'bravo');

      expect(workspace.back(), isTrue);
      expect(workspace.selectedNoteId, 'alpha');
      expect(workspace.canGoBack, isFalse);

      expect(workspace.forward(), isTrue);
      expect(workspace.frontTab!.folderId, 'work');
      expect(workspace.forward(), isTrue);
      expect(workspace.selectedNoteId, 'bravo');
      expect(workspace.canGoForward, isFalse);
      expect(_rowOf(workspace), [
        ['alpha'],
        'work',
        ['bravo'],
      ]);
    });

    test('a closed folder reopens, and opening it again forgets it', () {
      final workspace = _opened('alpha')
        ..openFolderInNewTab('work')
        ..closeTab(1);
      expect(workspace.recentlyClosed, isEmpty);
      expect(workspace.canReopen, isTrue);

      expect(workspace.reopen(), isTrue);
      expect(_rowOf(workspace), [
        ['alpha'],
        'work',
      ]);
      expect(workspace.frontTabIndex, 1);
      expect(workspace.canReopen, isFalse);

      workspace
        ..closeTab(1)
        ..openFolder('work');
      expect(workspace.canReopen, isFalse);
    });

    test('folder tabs survive a restart, in a form older builds skip', () {
      final store = _MemoryStore();
      _opened('alpha', store: store)
        ..openFolder('work')
        ..openFolder('home')
        ..closeTab(2)
        ..activateTab(1);
      final saved = store.data[EditorWorkspace.storeKey] as Map;
      expect((saved['tabs'] as List).last, {'folder': 'work'});

      final restored = _restored(store);
      expect(_rowOf(restored), [
        ['alpha'],
        'work',
      ]);
      expect(restored.frontTabIndex, 1);
      expect(restored.backNoteId, 'alpha');
      expect(restored.reopen(), isTrue);
      expect(_rowOf(restored), [
        ['alpha'],
        'work',
        'home',
      ]);
    });

    test('a deleted folder leaves the tabs, the closed ones and Back', () {
      final workspace = _opened('alpha')
        ..openToSide('bravo')
        ..openFolder('work')
        ..openFolderInNewTab('home')
        ..closeTab(2);

      expect(
        workspace.reconcileFolders((id) => id != 'work' && id != 'home'),
        isTrue,
      );
      expect(_rowOf(workspace), [
        ['alpha', 'bravo'],
      ]);
      expect(workspace.selectedNoteId, 'bravo');
      expect(workspace.canReopen, isFalse);
      expect(workspace.backNoteId, 'alpha');
      expect(workspace.reconcileFolders((_) => false), isFalse);
    });
  });
}
