import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import '../data/notes_store.dart';
import '../data/record_book.dart';
import '../data/stamped.dart';
import 'memory_words.dart';

/// A record of what Kapy AI remembers, on the account's record stream beside
/// tasks, tags, folders and chats, sealed under the account's key like them.
/// The record's id is the memory's own random id, as a folder's is, so the
/// server sees one more record it cannot open. A build from before memories
/// keeps a record of a kind it does not know by its id alone and never sends
/// it, so it shows nothing and loses nothing.
const String memoryKind = 'memory';

/// The longest a memory is, in characters.
const int memoryTextMax = 300;

/// The most memories this device keeps. Remembering one more lets the oldest
/// go, so the account's record stream, which tasks share, never fills.
const int memoriesMax = 200;

/// A lasting fact or preference the person told Kapy AI, in their words.
@immutable
class KapyMemory {
  const KapyMemory({
    required this.id,
    required this.text,
    required this.createdAt,
    this.extra = const {},
  });

  final String id;

  /// Its words, with the moment they were last set, so an edit on one device
  /// and another on a second settle the same way everywhere.
  final Stamped<String> text;
  final int createdAt;

  /// Fields a later build wrote, kept and written back.
  final Map<String, Object?> extra;

  static const _known = {'kind', 'memoryId', 'text', 'createdAt'};

  KapyMemory merge(KapyMemory other) => KapyMemory(
    id: id,
    text: text.merge(other.text),
    createdAt: createdAt < other.createdAt ? createdAt : other.createdAt,
    extra: mergeExtra(extra, other.extra),
  );

  Map<String, Object?> toPayload() => {
    ...extra,
    'kind': memoryKind,
    'memoryId': id,
    'text': text.toJson(),
    'createdAt': createdAt,
  };

  /// Null for a payload that isn't a memory, or names a record other than
  /// [id]: a payload moved onto another record is not taken for it.
  static KapyMemory? fromPayload(String id, Object? raw) {
    if (raw is! Map || raw['kind'] != memoryKind || raw['memoryId'] != id) {
      return null;
    }
    final text = Stamped.fromJson<String>(raw['text']);
    final createdAt = raw['createdAt'];
    if (text == null || text.v.trim().isEmpty || createdAt is! int) {
      return null;
    }
    return KapyMemory(
      id: id,
      text: Stamped(_clip(text.v), text.at),
      createdAt: createdAt,
      extra: extraOf(raw, _known),
    );
  }
}

String _clip(String text) {
  final runes = text.trim().runes;
  return runes.length <= memoryTextMax
      ? text.trim()
      : String.fromCharCodes(runes.take(memoryTextMax)).trim();
}

/// What remembering one thing did: the memory kept, and any it replaced,
/// such as an older name. Null [saved] when it was already remembered.
typedef MemorySave = ({KapyMemory? saved, List<KapyMemory> replaced});

/// Everything Kapy AI remembers, on this device in the app's [LocalStore],
/// and synced with the account's other records while signed in. The switch
/// is this device's own.
class KapyMemories extends ChangeNotifier {
  KapyMemories(this._store, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final LocalStore _store;
  final DateTime Function() _now;

  static const String _key = 'kapyAi.memory.v1';

  final _book = RecordBook<KapyMemory>(
    keepDeleted: false,
    merge: (mine, theirs) => mine.merge(theirs),
    encode: (memory) => memory.toPayload(),
    decode: KapyMemory.fromPayload,
  );

  bool _on = true;

  /// Whether Kapy AI saves and uses memories. On unless turned off here.
  bool get on => _on;
  set on(bool value) {
    if (value == _on) return;
    _on = value;
    _changed();
  }

  /// Newest first.
  List<KapyMemory> get all => _all ??= [
    for (final slot in _book.slots.values)
      if (!slot.deleted) slot.value,
  ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  List<KapyMemory>? _all;

  Future<bool>? _loading;

  /// Whether [load] has read what this device holds.
  bool get loaded => _loaded;
  bool _loaded = false;

  /// Reads what this device holds, once. False the first time, when a build
  /// from before memories may have read the record stream past them.
  Future<bool> load() => _loading ??= _load();

  Future<bool> _load() async {
    await _store.load();
    final raw = _store.data[_key];
    _loaded = true;
    if (raw is! Map) {
      _store.put(_key, _toJson());
      return false;
    }
    _on = raw['on'] != false;
    _book.load(raw['memories']);
    _all = null;
    notifyListeners();
    return true;
  }

  Map<String, Object?> _toJson() => {'on': _on, 'memories': _book.toJson()};

  int _stamp() => _now().millisecondsSinceEpoch;

  /// Keeps [text], unless it is already remembered in other words that read
  /// the same. One that says the same thing as an older one, such as a new
  /// name, replaces it.
  MemorySave remember(String text) {
    final words = _clip(text);
    if (words.isEmpty) return (saved: null, replaced: const []);
    final same = sameMemory(words);
    if (all.any((memory) => sameMemory(memory.text.v) == same)) {
      return (saved: null, replaced: const []);
    }
    final slot = memorySlot(words);
    final replaced = [
      if (slot != null)
        for (final memory in all)
          if (memorySlot(memory.text.v) == slot) memory,
    ];
    final now = _stamp();
    for (final memory in replaced) {
      _book.delete(memory.id, now);
    }
    final kept = [
      for (final memory in all)
        if (!replaced.contains(memory)) memory,
    ];
    final over = kept.length - memoriesMax + 1;
    for (final memory in kept.reversed.take(over < 0 ? 0 : over)) {
      _book.delete(memory.id, now);
    }
    final memory = KapyMemory(
      id: NotesStore.newId(),
      text: Stamped(words, now),
      createdAt: now,
    );
    _book.write(memory.id, memory, now);
    _changed();
    return (saved: memory, replaced: replaced);
  }

  /// New words for [id]. Empty words forget it.
  void edit(String id, String text) {
    final memory = _book.live(id);
    if (memory == null) return;
    final words = _clip(text);
    if (words.isEmpty) return forget([id]);
    if (words == memory.text.v) return;
    final now = _stamp();
    final at = now > memory.text.at ? now : memory.text.at + 1;
    _book.write(
      id,
      KapyMemory(
        id: id,
        text: Stamped(words, at),
        createdAt: memory.createdAt,
        extra: memory.extra,
      ),
      now,
    );
    _changed();
  }

  void forget(Iterable<String> ids) {
    final now = _stamp();
    var changed = false;
    for (final id in ids) {
      if (_book.live(id) == null) continue;
      _book.delete(id, now);
      changed = true;
    }
    if (changed) _changed();
  }

  /// Forgets everything, and returns what it was, for Undo.
  List<KapyMemory> forgetAll() {
    final gone = all;
    forget([for (final memory in gone) memory.id]);
    return gone;
  }

  /// Undo: [memories] remembered again as they were.
  void bringBack(Iterable<KapyMemory> memories) {
    final now = _stamp();
    var changed = false;
    for (final memory in memories) {
      if (_book.live(memory.id) != null) continue;
      _book.write(memory.id, memory, now);
      changed = true;
    }
    if (changed) _changed();
  }

  // ---------------------------------------------------------------------
  // Sync

  /// Whether memories reach the account's other devices, which `TaskSync`
  /// says for as long as it runs, whatever the plan.
  bool get syncing => _syncing;
  set syncing(bool value) {
    if (value == _syncing) return;
    _syncing = value;
    notifyListeners();
  }

  bool _syncing = false;

  bool get owes => _book.owes;

  List<OwedRecord> owed() => _book.owed(memoryKind);

  void acknowledge(OwedRecord item) {
    _book.acknowledge(item.key, item.updatedAt);
    _save();
  }

  void applyRemote(KapyMemory memory, int updatedAt) {
    _book.applyRemote(memory.id, memory, updatedAt);
    _changed();
  }

  void applyRemoteDelete(String id, int updatedAt) {
    if (_book.applyRemoteDelete(id, updatedAt)) _changed();
  }

  /// Signing out, or a new key: every memory stays, owed to the account
  /// again.
  void forgetAccount() {
    _book.forgetAccount();
    _changed();
  }

  /// Letting go of this device's things on signing in as someone else.
  void clear() {
    _book.slots.clear();
    _changed();
  }

  bool _held = false;
  bool _unsaved = false;
  bool _untold = false;

  /// Defers the file write and the telling until [release], so a pull of
  /// many records writes once.
  void hold() => _held = true;

  void release() {
    _held = false;
    if (_unsaved) _save();
    if (_untold) {
      _untold = false;
      notifyListeners();
    }
  }

  void _save() {
    _unsaved = _held;
    if (!_held) _store.put(_key, _toJson());
  }

  void _changed() {
    _all = null;
    _save();
    if (_held) {
      _untold = true;
    } else {
      notifyListeners();
    }
  }
}
