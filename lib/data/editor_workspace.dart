import 'package:flutter/foundation.dart';

import 'local_store.dart';
import 'writing_streak.dart';

/// Which part of a pane a dragged note is over, across its width.
enum PaneDropZone { left, center, right }

/// What letting go of a dragged note would do.
enum PaneDropAction {
  /// The note takes the place of the one in the pane under it.
  replace,

  /// The note is already open in another pane, and the two trade places.
  swap,

  /// A new pane opens beside the one under the note, holding it.
  insert,

  /// The pane the note is already open in moves beside the one under it —
  /// or, dropped into an empty pane, moves into it.
  move,
}

/// A drop worked out before anything moves, so the overlay can show exactly
/// what [EditorWorkspace.drop] is about to do.
@immutable
class PaneDropPlan {
  const PaneDropPlan(this.action, this.zone);

  final PaneDropAction action;

  /// [PaneDropZone.left] or [PaneDropZone.right] where the note lands beside
  /// the pane, [PaneDropZone.center] where it lands in it. Not always the zone
  /// the pointer is in: with three panes open there is no room beside a pane,
  /// so its edges mean the pane itself.
  final PaneDropZone zone;

  @override
  bool operator ==(Object other) =>
      other is PaneDropPlan && other.action == action && other.zone == zone;

  @override
  int get hashCode => Object.hash(action, zone);
}

/// One editor column. It shows a single note, or none while it waits for one.
class EditorPane {
  EditorPane._(this.id, this._noteId);

  /// Stable for as long as the pane is open, whichever position it moves to,
  /// so the page can key the pane's own widgets to it.
  final int id;

  String? _noteId;

  /// Null in a pane that was split off and has not been given a note yet.
  String? get noteId => _noteId;
}

/// One tab: a note, up to [EditorWorkspace.maxPanes] of them side by side, or
/// a folder.
///
/// A tab of notes always holds a note. A pane may wait empty beside one, but
/// a tab whose last note leaves it closes. A folder fills its tab: the tab's
/// one pane stays empty, and nothing opens beside it.
class EditorTab {
  EditorTab._(this.id);

  /// Stable for as long as the tab is open, so the row can key it.
  final int id;

  final List<EditorPane> _panes = [];

  /// Each pane's share of the row, in the same order, summing to one.
  final List<double> _weights = [];
  int _active = 0;
  String? _folderId;
  bool _pinned = false;

  List<EditorPane> get panes => List.unmodifiable(_panes);

  /// The notes in the tab, left to right.
  List<String> get noteIds => [for (final pane in _panes) ?pane.noteId];

  /// The note the tab goes by: the focused pane's, or while that pane waits
  /// for one, the first beside it. Null in a folder's tab.
  String? get noteId => _panes[_active].noteId ?? noteIds.firstOrNull;

  /// The folder the tab shows, or null in a tab of notes.
  String? get folderId => _folderId;

  /// Whether the tab is pinned, which keeps it among the first on the row.
  bool get pinned => _pinned;

  int _paneOf(String noteId) =>
      _panes.indexWhere((pane) => pane.noteId == noteId);
}

/// Where a note was open: its tab, the tab's place on the row, its pane in
/// the tab, and whether the tab was pinned.
typedef EditorPlace = ({int tabId, int at, int pane, bool pinned});

/// A note or a folder, as Back's walk keeps them.
typedef _Place = ({String id, bool folder});

/// A closed tab: its notes left to right, or its folder, and its place on
/// the row, where it had one.
typedef _Closed = ({List<String> notes, String? folderId, int? at});

/// The notes and folders open on the desktop: the tabs over the page, the
/// notes side by side in the tab in front, and how wide each of them is.
///
/// There is one set of tabs, and the note on screen is always in one of them.
/// [open] shows a note in its tab: the one it has, or a new one right after
/// the tab in front. [openInNewTab] opens one behind. [openFolder] and
/// [openFolderInNewTab] do the same with a folder. A note or a folder is open
/// in one place at most. Pinned tabs come first. Only a person's own choice
/// opens, closes or brings forward a tab.
///
/// Tabs belong to this device and are never synced. They come back after a
/// restart as they were, whatever the day. A day is a [WritingStreak.dayOf]
/// number.
///
/// This owns only placement. Text, caret, undo and calculation stay inside the
/// ordinary [NoteEditor] each pane builds.
class EditorWorkspace {
  EditorWorkspace(this._store);

  static const String storeKey = 'editorWorkspace.v1';
  static const int maxPanes = 3;

  /// How many closed tabs [reopen] can bring back.
  static const int closedLimit = 20;

  /// How far back [back] reaches.
  static const int historyLimit = 50;

  final LocalStore _store;

  /// The tabs, in the order the row shows them.
  final List<EditorTab> _tabs = [];

  /// The same tabs, most recently used first: the order they keep their
  /// place on the row in, and the order a closed tab hands the front on in.
  final List<EditorTab> _recent = [];
  int _front = 0;

  /// The notes and folders shown, most recently first: what [back] walks.
  final List<_Place> _used = [];

  /// How far [back] has walked down [_used]. Anything else settles the walk,
  /// so it always starts from what is on screen.
  int _step = 0;

  /// Closed tabs, most recently closed first.
  final List<_Closed> _closed = [];

  /// The day the app last started on.
  int? _day;

  /// The tab [walk] opened, which follows the walk while it lasts.
  EditorTab? _walkTab;

  /// The blank note the day started on.
  String? _draft;
  int _nextId = 0;

  List<EditorTab> get tabs => List.unmodifiable(_tabs);

  /// The tabs, most recently used first.
  List<EditorTab> get recentTabs => List.unmodifiable(_recent);

  EditorTab? get frontTab => _tabs.isEmpty ? null : _tabs[_front];
  int get frontTabIndex => _front;

  /// Closed tabs of notes, most recently closed first, by the notes each one
  /// held. Closed folders aren't listed, though [reopen] brings them back too.
  @visibleForTesting
  List<List<String>> get recentlyClosed => [
    for (final tab in _closed)
      if (tab.folderId == null) List.unmodifiable(tab.notes),
  ];

  /// Whether [reopen] has a closed tab to bring back.
  bool get canReopen => _closed.isNotEmpty;

  /// The blank note the day started on, so a restart can still tell it from
  /// a note somebody emptied on purpose.
  String? get draft => _draft;
  set draft(String? value) {
    _draft = value;
    _persist();
  }

  bool get canGoBack => _step + 1 < _used.length;
  bool get canGoForward => _step > 0;

  /// The note [back] would show, or null where it shows a folder or nothing.
  String? get backNoteId => canGoBack ? _noteAt(_step + 1) : null;

  /// The note [forward] would show, or null where it shows a folder or
  /// nothing.
  String? get forwardNoteId => canGoForward ? _noteAt(_step - 1) : null;

  String? _noteAt(int index) => switch (_used[index]) {
    (:final id, folder: false) => id,
    _ => null,
  };

  /// The panes of the tab in front.
  List<EditorPane> get panes => List.unmodifiable(frontTab?._panes ?? const []);
  int get paneCount => frontTab?._panes.length ?? 0;
  int get activePane => frontTab?._active ?? 0;
  bool get isSplit => paneCount > 1;

  /// Each pane's share of the row, left to right.
  List<double> get weights =>
      List.unmodifiable(frontTab?._weights ?? const <double>[]);

  /// The note in the focused pane of the tab in front: what the toolbar, the
  /// list's highlight and every note-wide shortcut act on. Null while that
  /// pane is empty.
  String? get selectedNoteId => switch (frontTab) {
    final tab? => tab._panes[tab._active].noteId,
    null => null,
  };

  /// The notes on screen.
  Set<String> get openNoteIds => {...?frontTab?.noteIds};

  /// Every note with a tab, on screen or behind.
  Set<String> get tabbedNoteIds => {for (final tab in _tabs) ...tab.noteIds};

  /// How many tabs, from the front of the row, are pinned.
  int get pinnedCount => _tabs.takeWhile((tab) => tab._pinned).length;

  /// The day the app last started on.
  int? get day => _day;

  /// Where [noteId] is on screen, or -1.
  int paneOf(String noteId) => frontTab?._paneOf(noteId) ?? -1;

  /// The tab [noteId] is open in, or -1.
  int tabOf(String noteId) =>
      _tabs.indexWhere((tab) => tab._paneOf(noteId) >= 0);

  /// The tab [folderId] is open in, or -1.
  int folderTabOf(String folderId) =>
      _tabs.indexWhere((tab) => tab._folderId == folderId);

  /// Whether another pane can open beside the focused one. Not beside an empty
  /// pane: a second blank next to the first is only another thing to close.
  bool get canSplit => paneCount < maxPanes && selectedNoteId != null;

  /// Restores the tabs that still hold notes, pinned ones first, and the
  /// folders' tabs, which [reconcileFolders] checks once the folders are read.
  /// Then it brings [launchNoteId], the note Settings opens on launch,
  /// forward: in its tab where it has one, in a new tab where not.
  ///
  /// A file written before there were tabs holds one tab's panes, and belongs
  /// to [today]. With no file at all, [firstNoteId] opens. A file whose tabs
  /// were all closed opens none.
  void load({
    required Iterable<String> availableNoteIds,
    required int today,
    String? launchNoteId,
    String? firstNoteId,
  }) {
    final available = availableNoteIds.toSet();
    _tabs.clear();
    _recent.clear();
    _used.clear();
    _closed.clear();
    _front = 0;
    _step = 0;
    _day = today;
    _draft = null;
    _walkTab = null;

    final raw = _store.data[storeKey];
    if (raw is Map) {
      final placed = <String>{};
      final placedFolders = <String>{};
      final saved = raw['tabs'];
      final restored = _readTabs(
        saved is List ? saved : [raw],
        available,
        placed: placed,
        placedFolders: placedFolders,
      );
      _tabs.addAll(restored.values);
      if (raw['tab'] case final int index when restored[index] != null) {
        _front = _tabs.indexOf(restored[index]!);
      }
      _recent.addAll(_recentOf(restored, raw['recent'], front: frontTab));
      // A day's notes were the tabs until this build, with the person's own
      // put aside: those come back after them, so nothing they had open goes.
      if (raw['kept'] case {'tabs': final List kept}) {
        for (final tab in _readTabs(
          kept,
          available,
          placed: placed,
          placedFolders: placedFolders,
        ).values) {
          _tabs.add(tab);
          _recent.add(tab);
        }
      }
      final front = frontTab;
      final pinned = [..._tabs.where((tab) => tab._pinned)];
      _tabs
        ..removeWhere((tab) => tab._pinned)
        ..insertAll(0, pinned);
      if (front != null) _front = _tabs.indexOf(front);
      _used.addAll(
        <_Place>{
          if (frontTab?.folderId case final folderId?)
            (id: folderId, folder: true)
          else if (selectedNoteId case final id?)
            (id: id, folder: false),
          if (raw['used'] case final List used)
            for (final entry in used)
              if (entry is String && available.contains(entry))
                (id: entry, folder: false)
              else if (entry case {'folder': final String folderId})
                (id: folderId, folder: true),
        }.take(historyLimit),
      );
      if (raw['closed'] case final List closed) {
        final places = switch (raw['closedAt']) {
          final List places => places,
          _ => const [],
        };
        for (final (index, entry) in closed.indexed) {
          final at = switch (places.elementAtOrNull(index)) {
            final int at when at >= 0 => at,
            _ => null,
          };
          if (entry case {'folder': final String folderId}) {
            if (placedFolders.add(folderId)) {
              _closed.add((notes: [], folderId: folderId, at: at));
            }
          } else if (entry is List) {
            final kept = [
              for (final id in entry)
                if (id is String && available.contains(id) && placed.add(id))
                  id,
            ];
            if (kept.isNotEmpty) {
              _closed.add((notes: kept, folderId: null, at: at));
            }
          }
          if (_closed.length == closedLimit) break;
        }
      }
      if (raw['day'] case final int day) _day = day;
      if (raw['draft'] case final String draft when available.contains(draft)) {
        _draft = draft;
      }
    }

    final opening = available.contains(launchNoteId)
        ? launchNoteId
        : raw is! Map && available.contains(firstNoteId)
        ? firstNoteId
        : null;
    if (opening != null) {
      if (!_reveal(opening)) _addTab([opening], front: true);
      _use(opening);
    }
  }

  /// The tabs [saved] holds, by their place in it, with only the notes still
  /// [available]. A note or a folder already in [placed] or [placedFolders]
  /// is left out, and each one taken is added there.
  Map<int, EditorTab> _readTabs(
    List<Object?> saved,
    Set<String> available, {
    required Set<String> placed,
    required Set<String> placedFolders,
  }) {
    final read = <int, EditorTab>{};
    for (final (index, entry) in saved.indexed) {
      final pinned = entry is Map && entry['pinned'] == true;
      if (entry case {'folder': final String folderId}) {
        if (placedFolders.add(folderId)) {
          read[index] = _folderTab(folderId).._pinned = pinned;
        }
        continue;
      }
      if (entry is! Map || entry['panes'] is! List) continue;
      final notes = entry['panes'] as List;
      final weights = entry['weights'];
      final tab = EditorTab._(_nextId++);
      for (final (at, id) in notes.indexed) {
        if (id is! String || !available.contains(id) || !placed.add(id)) {
          continue;
        }
        final weight = weights is List && at < weights.length
            ? weights[at]
            : null;
        tab._panes.add(_newPane(id));
        tab._weights.add(
          weight is num && weight.isFinite && weight > 0
              ? weight.toDouble()
              : 1,
        );
        if (tab._panes.length == maxPanes) break;
      }
      if (tab._panes.isEmpty) continue;
      _normalize(tab);
      if (entry['active'] case final String id when tab._paneOf(id) >= 0) {
        tab._active = tab._paneOf(id);
      }
      read[index] = tab.._pinned = pinned;
    }
    return read;
  }

  /// The tabs [read], most recently used first: [front], then as [order]
  /// lists their places, then any it leaves out in the row's order.
  static List<EditorTab> _recentOf(
    Map<int, EditorTab> read,
    Object? order, {
    required EditorTab? front,
  }) => [
    ...{
      ?front,
      if (order is List)
        for (final index in order) ?read[index],
      ...read.values,
    },
  ];

  /// Counts [today] as the day the app started on. True when that's a new
  /// day, which is when its blank page opens. Nothing closes.
  bool startDay(int today) {
    if (_day == today) return false;
    _day = today;
    _persist();
    return true;
  }

  /// Shows [noteId] in its tab: where it is open already, in the empty pane
  /// the tab in front waits with, or in a new tab right after the tab in
  /// front. Returns whether anything moved.
  bool open(String noteId) {
    _settle();
    _walkTab = null;
    final before = (frontTab, activePane, selectedNoteId);
    _show(noteId);
    final moved =
        before != (frontTab, activePane, selectedNoteId) ||
        _used.firstOrNull != (id: noteId, folder: false);
    _use(noteId);
    _persist();
    return moved;
  }

  /// Shows [noteId] as ↑ and ↓ pass it in the list: where it is open
  /// already, or in the one tab the walk opened right after the tab it began
  /// on, which follows the walk to each note it passes. [begins] starts a new
  /// walk.
  void walk(String noteId, {required bool begins}) {
    if (begins) _walkTab = null;
    _settle();
    final walkTab = _walkTab;
    if (tabOf(noteId) < 0 &&
        walkTab != null &&
        _tabs.contains(walkTab) &&
        walkTab.folderId == null &&
        walkTab._panes.length == 1) {
      _forgetClosed(noteId);
      walkTab._panes.single._noteId = noteId;
      _front = _tabs.indexOf(walkTab);
    } else {
      final opens = tabOf(noteId) < 0;
      _show(noteId);
      if (opens) _walkTab = frontTab;
    }
    _use(noteId);
    _persist();
  }

  /// Opens [noteId] in a new tab right after the tab in front, behind it, or
  /// with [front] in front of it. The tab that was in front stays
  /// open either way. False where it is open already.
  bool openInNewTab(String noteId, {bool front = false}) {
    if (tabOf(noteId) >= 0) return false;
    _settle();
    if (_addTab([noteId], front: front) == frontTab) _use(noteId);
    _persist();
    return true;
  }

  /// Shows [folderId] in its tab: the one it has, or a new one right after
  /// the tab in front. Returns whether anything moved.
  bool openFolder(String folderId) {
    _settle();
    final before = (frontTab, frontTab?.folderId);
    _showFolder(folderId);
    final moved =
        before != (frontTab, frontTab?.folderId) ||
        _used.firstOrNull != (id: folderId, folder: true);
    _use(folderId, folder: true);
    _persist();
    return moved;
  }

  /// Opens [folderId] in a new tab right after the tab in front, behind it,
  /// or with [front] in front of it. False where it has a tab already.
  bool openFolderInNewTab(String folderId, {bool front = false}) {
    if (folderTabOf(folderId) >= 0) return false;
    _settle();
    if (_addTab(const [], front: front, folderId: folderId) == frontTab) {
      _use(folderId, folder: true);
    }
    _persist();
    return true;
  }

  /// Walks back to the note or folder shown before what is on screen: where
  /// it is open, or in front.
  bool back() {
    if (!canGoBack) return false;
    _step++;
    _showPlace(_used[_step]);
    _persist();
    return true;
  }

  /// Walks forward again, towards what was shown last.
  bool forward() {
    if (!canGoForward) return false;
    _step--;
    _showPlace(_used[_step]);
    _persist();
    return true;
  }

  /// Puts [to] in the pane [from] is open in, in the same tab and place, as a
  /// copy kept of a note shared with you takes that note's place. False where
  /// [from] isn't open or [to] is already.
  bool replace(String from, String to) {
    final index = tabOf(from);
    if (index < 0 || tabOf(to) >= 0) return false;
    final tab = _tabs[index];
    tab._panes[tab._paneOf(from)] = _newPane(to);
    for (final (at, place) in _used.indexed) {
      if (place == (id: from, folder: false)) {
        _used[at] = (id: to, folder: false);
      }
    }
    _persist();
    return true;
  }

  /// Where [noteId] is open, for [restore] to put it back after it leaves.
  EditorPlace? placeOf(String noteId) {
    final index = tabOf(noteId);
    if (index < 0) return null;
    final tab = _tabs[index];
    return (
      tabId: tab.id,
      at: index,
      pane: tab._paneOf(noteId),
      pinned: tab._pinned,
    );
  }

  /// Opens [noteId] again where [place] had it, in front: back in its pane
  /// where its tab is still open with room, or else in a tab of its own at
  /// its old place, pinned as it was. False where it is open already.
  bool restore(String noteId, EditorPlace place) {
    if (tabOf(noteId) >= 0) return false;
    _settle();
    final index = _tabs.indexWhere((tab) => tab.id == place.tabId);
    if (index >= 0 &&
        _tabs[index].folderId == null &&
        _tabs[index]._panes.length < maxPanes) {
      final tab = _tabs[index];
      final pane = place.pane.clamp(0, tab._panes.length);
      _insert(tab, pane, noteId);
      tab._active = pane;
      _front = index;
    } else {
      final tab = _addTab([noteId], front: true);
      if (place.pinned) pin(_tabs.indexOf(tab), pin: true);
      moveTab(_tabs.indexOf(tab), place.at);
    }
    _use(noteId);
    _persist();
    return true;
  }

  /// Brings the tab at [index] to the front.
  bool activateTab(int index) {
    if (index < 0 || index >= _tabs.length) return false;
    _settle();
    final moved = index != _front;
    _front = index;
    _useFront();
    _persist();
    return moved;
  }

  /// Closes the tab at [index], for [reopen] to bring back unless [remember]
  /// is false, as for a tab whose note goes as it closes. Where it was in
  /// front, the tab beside it takes its place: on its right, or on its left
  /// for the last.
  bool closeTab(int index, {bool remember = true}) {
    if (index < 0 || index >= _tabs.length) return false;
    _settle();
    if (remember) _remember(_tabs[index]);
    _removeTab(index);
    _persist();
    return true;
  }

  /// Closes every tab but the one at [index], the least recently used first,
  /// so [reopen] brings back the most recent of them first.
  void closeOthers(int index) {
    if (index < 0 || index >= _tabs.length) return;
    _settle();
    final kept = _tabs[index];
    for (final tab in _recent.reversed.toList()) {
      if (tab == kept) continue;
      _remember(tab);
      _removeTab(_tabs.indexOf(tab));
    }
    _front = 0;
    _useFront();
    _persist();
  }

  /// Opens the tab closed most recently again, in front and in its place on
  /// the row: its notes side by side as they were, or its folder. A note
  /// opened elsewhere since stays where it is. Returns whether a tab came
  /// back.
  bool reopen() {
    if (_closed.isEmpty) return false;
    _settle();
    final (:notes, :folderId, :at) = _closed.removeAt(0);
    final kept = [
      for (final id in notes)
        if (tabOf(id) < 0) id,
    ];
    final back = folderId != null || kept.isNotEmpty;
    if (back) {
      final tab = _addTab(kept, front: true, folderId: folderId);
      if (at != null) {
        _tabs.remove(tab);
        _front = at.clamp(pinnedCount, _tabs.length);
        _tabs.insert(_front, tab);
      }
      _useFront();
    }
    _persist();
    return back;
  }

  /// Pins the tab at [index], which moves to just after the tabs pinned
  /// already, or with [pin] false unpins it, which moves to just after the
  /// tabs still pinned. The tab in front stays in front.
  bool pin(int index, {required bool pin}) {
    if (index < 0 || index >= _tabs.length || _tabs[index]._pinned == pin) {
      return false;
    }
    final front = frontTab!;
    final tab = _tabs.removeAt(index).._pinned = pin;
    _tabs.insert(pinnedCount, tab);
    _front = _tabs.indexOf(front);
    _persist();
    return true;
  }

  /// Moves the tab at [from] to [to], a pinned tab among the pinned and any
  /// other among the rest. The tab in front stays in front.
  bool moveTab(int from, int to) {
    if (from < 0 || from >= _tabs.length) return false;
    final pinned = pinnedCount;
    final place = from < pinned
        ? to.clamp(0, pinned - 1)
        : to.clamp(pinned, _tabs.length - 1);
    if (place == from) return false;
    final front = frontTab!;
    _tabs.insert(place, _tabs.removeAt(from));
    _front = _tabs.indexOf(front);
    _persist();
    return true;
  }

  /// Opens an empty pane to the right of the focused one, and focuses it.
  bool split() {
    if (!canSplit) return false;
    _settle();
    final tab = frontTab!;
    _insert(tab, tab._active + 1, null);
    tab._active++;
    _persist();
    return true;
  }

  /// Puts [noteId] beside the focused note in the tab in front: into an empty
  /// pane if one is waiting, into a new pane while there is room for one, and
  /// into the neighbouring pane once three are open. A note open in another
  /// tab moves here. A folder fills its tab, so there the note opens in the
  /// folder's place.
  bool openToSide(String noteId) {
    final tab = frontTab;
    if (tab == null || tab.folderId != null) return open(noteId);
    _settle();
    final existing = tab._paneOf(noteId);
    if (existing >= 0) {
      tab._active = existing;
    } else {
      _detach(noteId);
      _forgetClosed(noteId);
      final empty = tab._panes.indexWhere((pane) => pane.noteId == null);
      if (empty >= 0) {
        tab._panes[empty]._noteId = noteId;
        tab._active = empty;
      } else if (tab._panes.length < maxPanes) {
        _insert(tab, tab._active + 1, noteId);
        tab._active++;
      } else {
        tab._active = _neighbour(tab);
        tab._panes[tab._active]._noteId = noteId;
      }
    }
    _front = _tabs.indexOf(tab);
    _use(noteId);
    _persist();
    return true;
  }

  /// The note [openToSide] would take off the screen: only ever the
  /// neighbour's, once three full panes leave nowhere else for it to go.
  String? displacedByOpenToSide(String noteId) {
    final tab = frontTab;
    if (tab == null ||
        tab._paneOf(noteId) >= 0 ||
        tab._panes.length < maxPanes ||
        tab._panes.any((pane) => pane.noteId == null)) {
      return null;
    }
    return tab._panes[_neighbour(tab)].noteId;
  }

  /// The pane beside the focused one: on its right, or on its left for the
  /// last pane.
  int _neighbour(EditorTab tab) =>
      tab._active + 1 < tab._panes.length ? tab._active + 1 : tab._active - 1;

  bool activate(int index) {
    final tab = frontTab;
    if (tab == null ||
        index < 0 ||
        index >= tab._panes.length ||
        index == tab._active) {
      return false;
    }
    _settle();
    tab._active = index;
    _useFront();
    _persist();
    return true;
  }

  /// Closes the pane at [index] in the tab in front, and the panes left share
  /// the row evenly. Its note leaves the tab, and where it was the tab's last
  /// note the tab closes with it, as [closeTab] would.
  bool close(int index) {
    final tab = frontTab;
    if (tab == null ||
        tab._panes.length < 2 ||
        index < 0 ||
        index >= tab._panes.length) {
      return false;
    }
    _settle();
    if (tab._panes[index].noteId != null && tab.noteIds.length == 1) {
      _remember(tab);
      _removeTab(_front);
    } else {
      _removeAt(tab, index);
      _useFront();
    }
    _persist();
    return true;
  }

  /// What dropping [noteId] on [zone] of the pane at [target] would do, or
  /// null where it would leave every pane as it is.
  PaneDropPlan? planDrop(String noteId, int target, PaneDropZone zone) {
    final tab = frontTab;
    if (tab == null || target < 0 || target >= tab._panes.length) return null;
    final source = tab._paneOf(noteId);
    if (source == target) return null;

    if (zone != PaneDropZone.center) {
      if (source >= 0) {
        final beside = zone == PaneDropZone.left ? target - 1 : target + 1;
        if (source == beside) return null;
        return PaneDropPlan(PaneDropAction.move, zone);
      }
      if (tab._panes.length < maxPanes) {
        return PaneDropPlan(PaneDropAction.insert, zone);
      }
      // No room for a fourth pane, so the edges mean the pane itself.
    }

    if (source < 0) {
      return const PaneDropPlan(PaneDropAction.replace, PaneDropZone.center);
    }
    return tab._panes[target].noteId == null
        ? const PaneDropPlan(PaneDropAction.move, PaneDropZone.center)
        : const PaneDropPlan(PaneDropAction.swap, PaneDropZone.center);
  }

  /// Applies [planDrop], and focuses wherever the note lands. A note open in
  /// another tab moves here.
  bool drop(String noteId, int target, PaneDropZone zone) {
    final plan = planDrop(noteId, target, zone);
    if (plan == null) return false;
    _settle();
    final tab = frontTab!;
    if (tab._paneOf(noteId) < 0) {
      _detach(noteId);
      _forgetClosed(noteId);
    }
    final panes = tab._panes;
    final source = tab._paneOf(noteId);
    switch (plan.action) {
      case PaneDropAction.replace:
        panes[target]._noteId = noteId;
        tab._active = target;
      case PaneDropAction.swap:
        panes[source]._noteId = panes[target].noteId;
        panes[target]._noteId = noteId;
        tab._active = target;
      case PaneDropAction.insert:
        final index = plan.zone == PaneDropZone.left ? target : target + 1;
        _insert(tab, index, noteId);
        tab._active = index;
      case PaneDropAction.move when plan.zone == PaneDropZone.center:
        panes[target]._noteId = noteId;
        tab._active = target;
        _removeAt(tab, source);
      case PaneDropAction.move:
        // A pane keeps its own width as it moves: only the order changes.
        final pane = panes.removeAt(source);
        final weight = tab._weights.removeAt(source);
        final after = target > source ? target - 1 : target;
        final index = plan.zone == PaneDropZone.left ? after : after + 1;
        panes.insert(index, pane);
        tab._weights.insert(index, weight);
        tab._active = index;
    }
    _front = _tabs.indexOf(tab);
    _use(noteId);
    _persist();
    return true;
  }

  /// Takes notes that were archived, deleted or hidden out of the tabs, the
  /// closed ones and Back's walk. A pane that held one closes beside other
  /// panes, and a tab left with no note closes as × would close it, the tab
  /// beside it coming forward. Nothing opens in its place.
  ///
  /// A pane that was already empty is left alone: it is waiting for the
  /// reader to choose, and a note arriving in it unasked would be a surprise.
  bool reconcile(Iterable<String> availableNoteIds, {bool persist = true}) {
    final available = availableNoteIds.toSet();
    bool gone(String id) => !available.contains(id);
    bool goneNote(_Place place) => !place.folder && gone(place.id);
    final leaving = tabbedNoteIds.where(gone).toList();
    var changed = leaving.isNotEmpty || _used.any(goneNote);
    _settle();
    _used.removeWhere(goneNote);
    for (final tab in _closed) {
      if (tab.notes.any(gone)) changed = true;
      tab.notes.removeWhere(gone);
    }
    _closed.removeWhere((tab) => tab.folderId == null && tab.notes.isEmpty);
    if (_draft case final draft? when gone(draft)) _draft = null;
    for (final id in leaving) {
      _detach(id);
    }
    if (changed && persist) _persist();
    return changed;
  }

  /// Takes folders that were deleted out of the tabs, the closed ones and
  /// Back's walk. A folder's tab
  /// closes without counting as closed. Returns whether anything changed.
  bool reconcileFolders(bool Function(String folderId) live) {
    bool gone(String? folderId) => folderId != null && !live(folderId);
    bool goneFolder(_Place place) => place.folder && gone(place.id);
    final leaving = [
      for (final tab in _tabs)
        if (gone(tab.folderId)) tab,
    ];
    if (leaving.isEmpty &&
        !_closed.any((tab) => gone(tab.folderId)) &&
        !_used.any(goneFolder)) {
      return false;
    }
    _settle();
    for (final tab in leaving) {
      _removeTab(_tabs.indexOf(tab));
    }
    _closed.removeWhere((tab) => gone(tab.folderId));
    _used.removeWhere(goneFolder);
    _persist();
    return true;
  }

  /// Sets each pane's share of the row, left to right. A divider sets this on
  /// every pixel it is dragged, so it is written to disk lazily.
  set weights(List<double> value) {
    final tab = frontTab;
    if (tab == null ||
        value.length != tab._panes.length ||
        value.any((weight) => !weight.isFinite || weight <= 0)) {
      return;
    }
    final total = value.fold(0.0, (sum, weight) => sum + weight);
    var changed = false;
    for (var index = 0; index < value.length; index++) {
      final next = value[index] / total;
      if ((next - tab._weights[index]).abs() > 1e-9) changed = true;
      tab._weights[index] = next;
    }
    if (changed) _persist(immediate: false);
  }

  /// Gives every pane the same width.
  void equalizeWeights() {
    final tab = frontTab;
    if (tab == null) return;
    _share(tab);
    _persist();
  }

  /// Brings [noteId] forward where it is open: its tab to the front and its
  /// pane focused. False where it is open nowhere.
  bool _reveal(String noteId) {
    final index = tabOf(noteId);
    if (index < 0) return false;
    _front = index;
    _tabs[index]._active = _tabs[index]._paneOf(noteId);
    return true;
  }

  /// Puts [noteId] on screen: where it is open, in the empty pane the tab in
  /// front waits with, or in a new tab right after the tab in front.
  void _show(String noteId) {
    if (_reveal(noteId)) return;
    final tab = frontTab;
    if (tab != null &&
        tab.folderId == null &&
        tab._panes[tab._active].noteId == null) {
      _forgetClosed(noteId);
      tab._panes[tab._active]._noteId = noteId;
      return;
    }
    _addTab([noteId], front: true);
  }

  /// Puts [folderId] on screen: where it has a tab, or in a new tab right
  /// after the tab in front.
  void _showFolder(String folderId) {
    final index = folderTabOf(folderId);
    if (index >= 0) {
      _front = index;
    } else {
      _addTab(const [], front: true, folderId: folderId);
    }
  }

  void _showPlace(_Place place) =>
      place.folder ? _showFolder(place.id) : _show(place.id);

  /// A new tab at the end of the row holding [noteIds] side by side, or with
  /// [folderId] that folder, in front or right behind the tab in front.
  EditorTab _addTab(
    List<String> noteIds, {
    required bool front,
    String? folderId,
  }) {
    final tab = folderId == null
        ? EditorTab._(_nextId++)
        : _folderTab(folderId);
    for (final id in noteIds) {
      tab._panes.add(_newPane(id));
      tab._weights.add(1);
      _forgetClosed(id);
    }
    _share(tab);
    final at = _tabs.isEmpty
        ? 0
        : (_front + 1).clamp(pinnedCount, _tabs.length);
    _tabs.insert(at, tab);
    if (front || _tabs.length == 1) {
      _front = at;
      _recent.insert(0, tab);
    } else {
      _recent.insert(1, tab);
    }
    return tab;
  }

  /// A tab showing [folderId] in its one pane. The folder is no longer among
  /// the closed ones.
  EditorTab _folderTab(String folderId) {
    _forgetClosedFolder(folderId);
    return EditorTab._(_nextId++)
      .._folderId = folderId
      .._panes.add(_newPane(null))
      .._weights.add(1);
  }

  /// Takes the tab at [index] off the row, and its notes or folder out of
  /// Back's walk. Where it was in front, the tab beside it takes its place:
  /// on its right, or on its left for the last.
  void _removeTab(int index) {
    final tab = _tabs.removeAt(index);
    final notes = tab.noteIds;
    _recent.remove(tab);
    _used.removeWhere(
      (place) =>
          place.folder ? place.id == tab.folderId : notes.contains(place.id),
    );
    if (notes.contains(_draft)) _draft = null;
    if (tab == _walkTab) _walkTab = null;
    if (_tabs.isEmpty) {
      _front = 0;
    } else if (index == _front) {
      _front = index < _tabs.length ? index : _tabs.length - 1;
      _useFront();
    } else if (index < _front) {
      _front--;
    }
  }

  /// Takes [noteId] out of the tab it is open in. Its pane closes, and a tab
  /// left with no note closes, without counting as closed.
  void _detach(String noteId) {
    final index = tabOf(noteId);
    if (index < 0) return;
    final tab = _tabs[index];
    if (tab.noteIds.length > 1) {
      _removeAt(tab, tab._paneOf(noteId));
    } else {
      _removeTab(index);
    }
  }

  void _remember(EditorTab tab) {
    final at = _tabs.indexOf(tab);
    _closed.insert(0, (
      notes: tab.noteIds,
      folderId: tab.folderId,
      at: at < 0 ? null : at,
    ));
    if (_closed.length > closedLimit) _closed.length = closedLimit;
  }

  /// A note open again is no longer among the closed ones.
  void _forgetClosed(String noteId) {
    for (final tab in _closed) {
      tab.notes.remove(noteId);
    }
    _closed.removeWhere((tab) => tab.folderId == null && tab.notes.isEmpty);
  }

  /// Nor is a folder.
  void _forgetClosedFolder(String folderId) =>
      _closed.removeWhere((tab) => tab.folderId == folderId);

  /// Counts [id], a note's or with [folder] a folder's, as shown last, and
  /// its tab as used last.
  void _use(String id, {bool folder = false}) {
    final place = (id: id, folder: folder);
    _used
      ..remove(place)
      ..insert(0, place);
    if (_used.length > historyLimit) _used.length = historyLimit;
    final index = folder ? folderTabOf(id) : tabOf(id);
    if (index < 0) return;
    _recent
      ..remove(_tabs[index])
      ..insert(0, _tabs[index]);
  }

  /// Counts the tab in front as used last, by its folder or its focused note
  /// where it has one.
  void _useFront() {
    final tab = frontTab;
    if (tab == null) return;
    if (tab.folderId case final id?) return _use(id, folder: true);
    if (tab._panes[tab._active].noteId case final id?) return _use(id);
    _recent
      ..remove(tab)
      ..insert(0, tab);
  }

  /// Ends a walk with Back where it stands: what it reached becomes what was
  /// shown last.
  void _settle() {
    if (_step == 0) return;
    final (:id, :folder) = _used[_step];
    _step = 0;
    _use(id, folder: folder);
  }

  EditorPane _newPane(String? noteId) => EditorPane._(_nextId++, noteId);

  /// Opens a pane at [index], and every pane shares the row evenly again.
  ///
  /// Not cut out of one neighbour: halving the pane beside it leaves three
  /// notes at a quarter, a quarter and a half, which is nobody's idea of side
  /// by side. A width the reader wants is one divider drag away.
  void _insert(EditorTab tab, int index, String? noteId) {
    tab._panes.insert(index, _newPane(noteId));
    tab._weights.insert(index, 0);
    _share(tab);
  }

  /// Takes the pane at [index] away and shares the row evenly again. The focus,
  /// if the pane had it, goes to the pane on its left, or on its right for the
  /// first pane.
  void _removeAt(EditorTab tab, int index) {
    tab._panes.removeAt(index);
    tab._weights.removeAt(index);
    _share(tab);
    if (tab._active == index) {
      tab._active = index > 0 ? index - 1 : 0;
    } else if (tab._active > index) {
      tab._active--;
    }
  }

  void _share(EditorTab tab) {
    for (var index = 0; index < tab._weights.length; index++) {
      tab._weights[index] = 1 / tab._weights.length;
    }
  }

  void _normalize(EditorTab tab) {
    final weights = tab._weights;
    final total = weights.fold(0.0, (sum, weight) => sum + weight);
    for (var index = 0; index < weights.length; index++) {
      weights[index] = total > 0 ? weights[index] / total : 1 / weights.length;
    }
  }

  /// [tab] as the file keeps it: its folder, or its notes with their widths
  /// and the focused one. An empty pane is a question put to the reader, and
  /// a restart is not the moment to ask it again, so only panes holding a
  /// note are kept.
  static Map<String, Object?> _tabJson(EditorTab tab) => switch (tab.folderId) {
    final folderId? => {'folder': folderId, if (tab._pinned) 'pinned': true},
    null => {
      if (tab._pinned) 'pinned': true,
      'panes': tab.noteIds,
      'weights': [
        for (final (index, pane) in tab._panes.indexed)
          if (pane.noteId != null) tab._weights[index],
      ],
      'active': ?tab._panes[tab._active].noteId,
    },
  };

  void _persist({bool immediate = true}) {
    final value = <String, Object?>{
      'tabs': [for (final tab in _tabs) _tabJson(tab)],
      'tab': _front,
      'recent': [for (final tab in _recent) _tabs.indexOf(tab)],
      'used': [
        for (final (:id, :folder) in _used) folder ? {'folder': id} : id,
      ],
      'closed': [
        for (final (:notes, :folderId, at: _) in _closed)
          folderId == null ? List.of(notes) : {'folder': folderId},
      ],
      'closedAt': [for (final tab in _closed) tab.at],
      'day': ?_day,
      'draft': ?_draft,
    };
    if (immediate) {
      _store.putNow(storeKey, value);
    } else {
      // A divider can move hundreds of times in one drag. Match note and
      // caret writes by coalescing those pixels into one disk write.
      _store.put(storeKey, value);
    }
  }
}
