import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../crdt/note_doc.dart';
import '../sync/doc_store.dart';
import 'local_store.dart';
import 'note_days.dart';
import 'stamped.dart';
import 'task_lines.dart';
import 'task_repeat.dart';

/// What a task's line says, as [TaskEntry.words] holds it: SHA-256 of the
/// words after the box, trimmed, first 16 hex digits.
String wordsDigest(String words) =>
    sha256.convert(utf8.encode(words.trim())).toString().substring(0, 16);

/// What every id minted on this device alone starts with: a task met while
/// no account was there to name it. Never sent; see [TaskIndex.rekey].
const String localTaskIdPrefix = 'local-';

/// When a task is due: a minute of a calendar day, in the person's own time
/// wherever they are, like a note's day, so 10:00 stays 10:00 after a flight,
/// and whether it reminds. Mirrors `TaskTime` in packages/contract.
@immutable
class TaskTime {
  const TaskTime(this.day, this.minute, {required this.alert});

  /// Midnight of the day, local.
  final DateTime day;

  /// Minutes after midnight, 0 to 1439.
  final int minute;

  /// Whether a notification goes off at the time. A time without one still
  /// shows everywhere a time does.
  final bool alert;

  /// The moment it names, on this device's clock as it is set now.
  DateTime get start =>
      DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);

  Map<String, Object?> toJson() => {
    'day': dayKey(day),
    'minute': minute,
    'alert': alert,
  };

  /// Null for anything but a calendar day, a minute inside it and whether it
  /// reminds.
  static TaskTime? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['day'];
    final minute = raw['minute'];
    final alert = raw['alert'];
    if (key is! String ||
        minute is! int ||
        minute < 0 ||
        minute >= minutesInDay ||
        alert is! bool) {
      return null;
    }
    final day = dayOfKey(key);
    return day == null ? null : TaskTime(day, minute, alert: alert);
  }

  @override
  bool operator ==(Object other) =>
      other is TaskTime &&
      dayKey(other.day) == dayKey(day) &&
      other.minute == minute &&
      other.alert == alert;

  @override
  int get hashCode => Object.hash(dayKey(day), minute, alert);
}

/// Where a task sits on the calendar: its day, and its [time] when it has
/// an hour. A task with only a day has a null [time].
typedef TaskDue = ({DateTime day, TaskTime? time});

/// What the index holds about one task beyond its line: the plaintext of a
/// task record. Mirrors `TaskPayload` in packages/contract.
@immutable
class TaskEntry {
  const TaskEntry({
    required this.id,
    required this.noteId,
    required this.anchor,
    required this.words,
    required this.addedAt,
    this.enteredAt = 0,
    this.touchedAt = 0,
    this.dot = const Stamped(false, 0),
    this.doNow = const Stamped(false, 0),
    this.doneAt = const Stamped(null, 0),
    this.dismissed = const Stamped(false, 0),
    this.time = const Stamped(null, 0),
    this.day = const Stamped(null, 0),
    this.repeat = const Stamped(null, 0),
    this.ticks = const {},
    this.extra = const {},
  });

  /// The record id, derived from [noteId] and [anchor] under the account's
  /// key, so every device names this task the same way.
  final String id;
  final String noteId;

  /// `replica:counter` of the line's first character after its box.
  final String anchor;

  /// [wordsDigest] of the line, for finding it again once [anchor] is gone.
  final Stamped<String> words;
  final int addedAt;

  /// When it last went back in at the end; 0 until it first does.
  final int enteredAt;

  /// Last picked, edited or kept; 0 until then.
  final int touchedAt;

  /// Where it sits in the one list: the order it was added in, or went back
  /// in at the end.
  int get position => enteredAt == 0 ? addedAt : enteredAt;
  final Stamped<bool> dot;
  final Stamped<bool> doNow;
  final Stamped<int?> doneAt;
  final Stamped<bool> dismissed;

  /// When it is due; null when it has no time, and a stamp of 0 when it
  /// never had one, which the payload leaves out. Written stamp first: see
  /// [Stamped.toJsonStampFirst].
  final Stamped<TaskTime?> time;

  /// The day it sits on without an hour, midnight local; null when it has
  /// none, and a stamp of 0 when it never had one, which the payload leaves
  /// out. Written stamp first, like [time], so a build older than it keeps it
  /// as a field it doesn't know and never brings back a stale one. It counts
  /// only while [time] is null and is no older than it: see [onDay].
  final Stamped<DateTime?> day;

  /// The day it's on with no hour: [day], while it has no [time] and [day]
  /// was set no earlier than [time] was taken away. A build older than [day]
  /// that gives it a time makes it timed; one that takes a time away after
  /// [day] was set leaves it with no date, as that build showed.
  DateTime? get onDay {
    final on = day.v;
    return time.v == null && on != null && day.at >= time.at ? on : null;
  }

  /// The day it's on: its time's, or [onDay]. Null with no date.
  DateTime? get placedDay => time.v?.day ?? onDay;

  /// Its day and its time when it has an hour; null with no date.
  TaskDue? get due => switch (placedDay) {
    final day? => (day: day, time: time.v),
    null => null,
  };

  /// How it repeats; null when it doesn't, and a stamp of 0 when it never
  /// did, which the payload leaves out. Written stamp first, like [time].
  final Stamped<TaskRepeat?> repeat;

  /// The days a repeating task was ticked for: see [TaskTicks].
  final TaskTicks ticks;

  /// The rule while it can still come round: set, with a date to count
  /// from, a time's or a day's alone.
  TaskRepeat? get repeating => placedDay == null ? null : repeat.v;

  /// This task on [next] at the same minute and alert, or on [next] with no
  /// hour when it has only a day: how a repeating task moves on.
  TaskEntry _onNext(DateTime next, int stamp) => switch (time.v) {
    final t? => copyWith(
      time: Stamped(TaskTime(next, t.minute, alert: t.alert), stamp),
    ),
    null => copyWith(day: Stamped(next, stamp)),
  };

  /// Fields a later build wrote, kept and written back untouched.
  final Map<String, Object?> extra;

  static const _known = {
    'noteId',
    'anchor',
    'words',
    'addedAt',
    'enteredAt',
    'touchedAt',
    'dot',
    'doNow',
    'doneAt',
    'dismissed',
  };

  TaskEntry copyWith({
    Stamped<String>? words,
    int? enteredAt,
    int? touchedAt,
    Stamped<bool>? dot,
    Stamped<bool>? doNow,
    Stamped<int?>? doneAt,
    Stamped<bool>? dismissed,
    Stamped<TaskTime?>? time,
    Stamped<DateTime?>? day,
    Stamped<TaskRepeat?>? repeat,
    TaskTicks? ticks,
  }) => TaskEntry(
    id: id,
    noteId: noteId,
    anchor: anchor,
    words: words ?? this.words,
    addedAt: addedAt,
    enteredAt: enteredAt ?? this.enteredAt,
    touchedAt: touchedAt ?? this.touchedAt,
    dot: dot ?? this.dot,
    doNow: doNow ?? this.doNow,
    doneAt: doneAt ?? this.doneAt,
    dismissed: dismissed ?? this.dismissed,
    time: time ?? this.time,
    day: day ?? this.day,
    repeat: repeat ?? this.repeat,
    ticks: ticks ?? this.ticks,
    extra: extra,
  );

  /// This record given [time] and [repeat], stamped [at], as When saves
  /// them; a null [time] takes it off the calendar, its day and repeat
  /// too. The day and the rule are written only where they change, so a
  /// task that never had one carries none.
  TaskEntry timedAt(
    TaskTime? time, {
    required TaskRepeat? repeat,
    required int at,
  }) {
    final rule = time == null ? null : repeat;
    return copyWith(
      time: Stamped(time, at),
      day: day.v == null ? null : Stamped(null, at),
      repeat: this.repeat.v == rule ? null : Stamped(rule, at),
      touchedAt: at,
    );
  }

  /// This record on [day] with no hour and [repeat], stamped [at].
  TaskEntry onDayAt(
    DateTime day, {
    required TaskRepeat? repeat,
    required int at,
  }) => copyWith(
    time: Stamped(null, at),
    day: Stamped(dateOnlyOf(day), at),
    repeat: this.repeat.v == repeat ? null : Stamped(repeat, at),
    touchedAt: at,
  );

  /// This record with [place]'s time, day and repeat again, stamped [at],
  /// as an Undo puts it back. A field it never had and that [place] doesn't
  /// hold stays out of the payload, and the repeat is written only where it
  /// differs.
  TaskEntry placedBackAt(TaskPlace place, int at) => copyWith(
    time: time.at == 0 && place.time == null ? null : Stamped(place.time, at),
    day: day.at == 0 && place.day == null ? null : Stamped(place.day, at),
    repeat: repeat.v == place.repeat ? null : Stamped(place.repeat, at),
    touchedAt: at,
  );

  /// The same task under another record: this one's state, [id], [anchor]
  /// and [words]. For a task whose anchor went and whose line was found again.
  TaskEntry movedTo({
    required String id,
    required String anchor,
    required Stamped<String> words,
    String? noteId,
  }) => TaskEntry(
    id: id,
    noteId: noteId ?? this.noteId,
    anchor: anchor,
    words: words,
    addedAt: addedAt,
    enteredAt: enteredAt,
    touchedAt: touchedAt,
    dot: dot,
    doNow: doNow,
    doneAt: doneAt,
    dismissed: dismissed,
    time: time,
    day: day,
    repeat: repeat,
    ticks: ticks,
    extra: extra,
  );

  /// Field by field, so the result is the same whichever side merges, and
  /// whatever order the edits from two devices arrive in. Identity stays
  /// with this entry: merging two records for one line keeps the older.
  TaskEntry merge(TaskEntry other) => TaskEntry(
    id: id,
    noteId: noteId,
    anchor: anchor,
    words: words.merge(other.words),
    addedAt: addedAt < other.addedAt ? addedAt : other.addedAt,
    enteredAt: enteredAt > other.enteredAt ? enteredAt : other.enteredAt,
    touchedAt: touchedAt > other.touchedAt ? touchedAt : other.touchedAt,
    dot: dot.merge(other.dot),
    doNow: doNow.merge(other.doNow),
    doneAt: doneAt.merge(other.doneAt),
    dismissed: dismissed.merge(other.dismissed),
    time: time.merge(other.time),
    day: _mergeDay(day, other.day),
    repeat: repeat.merge(other.repeat),
    ticks: mergeTicks(ticks, other.ticks),
    extra: mergeExtra(extra, other.extra),
  ).movedPastTicks();

  /// [Stamped.merge] for a day, which JSON can't write as it is: a tie goes
  /// to the greater day key, the same on every device.
  static Stamped<DateTime?> _mergeDay(
    Stamped<DateTime?> mine,
    Stamped<DateTime?> theirs,
  ) {
    if (mine.at != theirs.at) return theirs.at > mine.at ? theirs : mine;
    String keyOf(DateTime? day) => jsonEncode(day == null ? null : dayKey(day));
    return keyOf(theirs.v).compareTo(keyOf(mine.v)) > 0 ? theirs : mine;
  }

  /// A repeating task ticked at [at] for the date it's on, or for [today]
  /// when that's later, since an overdue tick counts for the day it's made:
  /// the tick is recorded and the task moves to the first date after it.
  /// [last] when there's no date after it, and the task is done for good.
  ({TaskEntry entry, bool last, DateTime day}) tickRepeat({
    required int at,
    required DateTime today,
    required int stamp,
  }) {
    final rule = repeating!;
    final own = placedDay!;
    final day = own.isAfter(today) ? own : dateOnlyOf(today);
    final marked = capTicks({...ticks, dayKey(day): at});
    final next = rule.nextAfter(day);
    if (next == null) {
      return (entry: copyWith(ticks: marked), last: true, day: day);
    }
    return (
      entry: copyWith(ticks: marked)._onNext(next, stamp),
      last: false,
      day: day,
    );
  }

  /// The date a Skip would move a repeating task to: the first after the
  /// one it's on that's today or later. Null when there's none left.
  DateTime? skipTo(DateTime today) {
    final rule = repeating;
    final own = placedDay;
    if (rule == null || own == null) return null;
    final yesterday = dateOnlyOf(today).subtract(const Duration(days: 1));
    return rule.nextAfter(own.isAfter(yesterday) ? own : yesterday);
  }

  /// A repeating task never sits on, or before, a day it was ticked for:
  /// after two devices' ticks meet, its date moves on past the latest. The
  /// same on every device, since it reads only the merged fields.
  TaskEntry movedPastTicks() {
    final rule = repeating;
    final own = placedDay;
    if (rule == null || own == null) return this;
    final taken = takenDays(ticks);
    if (taken.isEmpty || own.isAfter(taken.last)) return this;
    final next = rule.nextAfter(taken.last);
    if (next == null) return this;
    return _onNext(next, time.v == null ? day.at : time.at);
  }

  Map<String, Object?> toPayload() => {
    ...extra,
    'noteId': noteId,
    'anchor': anchor,
    'words': words.toJson(),
    'addedAt': addedAt,
    'enteredAt': enteredAt,
    'touchedAt': touchedAt,
    'dot': dot.toJson(),
    'doNow': doNow.toJson(),
    'doneAt': doneAt.toJson(),
    'dismissed': dismissed.toJson(),
    if (time.at != 0) 'time': time.toJsonStampFirst((t) => t?.toJson()),
    if (day.at != 0)
      'day': day.toJsonStampFirst((d) => d == null ? null : dayKey(d)),
    if (repeat.at != 0) 'repeat': repeat.toJsonStampFirst((r) => r?.toJson()),
    if (ticks.isNotEmpty) 'ticks': ticks,
  };

  /// A task's repeat as a payload holds it, or null when it holds none this
  /// build can read: that one stays in [extra], written back as it came.
  static Stamped<TaskRepeat?>? _repeatOf(Object? raw) {
    if (raw is! Map || !raw.containsKey('v')) return null;
    final at = raw['at'];
    if (at is! int || at <= 0) return null;
    final v = raw['v'];
    if (v == null) return Stamped(null, at);
    final repeat = TaskRepeat.fromJson(v);
    return repeat == null ? null : Stamped(repeat, at);
  }

  /// A task's time as a payload holds it, or null when it holds none this
  /// build can read: that one stays in [extra], written back as it came.
  static Stamped<TaskTime?>? _timeOf(Object? raw) {
    if (raw is! Map || !raw.containsKey('v')) return null;
    final at = raw['at'];
    if (at is! int || at <= 0) return null;
    final v = raw['v'];
    if (v == null) return Stamped(null, at);
    final time = TaskTime.fromJson(v);
    return time == null ? null : Stamped(time, at);
  }

  /// A task's day as a payload holds it, or null when it holds none this
  /// build can read: that one stays in [extra], written back as it came.
  static Stamped<DateTime?>? _dayOf(Object? raw) {
    if (raw is! Map || !raw.containsKey('v')) return null;
    final at = raw['at'];
    if (at is! int || at <= 0) return null;
    final v = raw['v'];
    if (v == null) return Stamped(null, at);
    final day = v is String ? dayOfKey(v) : null;
    return day == null ? null : Stamped(day, at);
  }

  /// Null for a payload missing anything this build needs.
  static TaskEntry? fromPayload(String id, Object? raw) {
    if (raw is! Map) return null;
    final noteId = raw['noteId'];
    final anchor = raw['anchor'];
    final words = Stamped.fromJson<String>(raw['words']);
    final addedAt = raw['addedAt'];
    final enteredAt = raw['enteredAt'];
    final touchedAt = raw['touchedAt'];
    final dot = Stamped.fromJson<bool>(raw['dot']);
    final doNow = Stamped.fromJson<bool>(raw['doNow']);
    final doneAt = Stamped.fromJson<int?>(raw['doneAt']);
    final dismissed = Stamped.fromJson<bool>(raw['dismissed']);
    final time = _timeOf(raw['time']);
    final day = _dayOf(raw['day']);
    final repeat = _repeatOf(raw['repeat']);
    final ticks = ticksOf(raw['ticks']);
    if (noteId is! String ||
        anchor is! String ||
        words == null ||
        addedAt is! int ||
        enteredAt is! int ||
        touchedAt is! int ||
        dot == null ||
        doNow == null ||
        doneAt == null ||
        dismissed == null) {
      return null;
    }
    return TaskEntry(
      id: id,
      noteId: noteId,
      anchor: anchor,
      words: words,
      addedAt: addedAt,
      enteredAt: enteredAt,
      touchedAt: touchedAt,
      dot: dot,
      doNow: doNow,
      doneAt: doneAt,
      dismissed: dismissed,
      time: time ?? const Stamped(null, 0),
      day: day ?? const Stamped(null, 0),
      repeat: repeat ?? const Stamped(null, 0),
      ticks: ticks ?? const {},
      extra: {
        for (final entry in raw.entries)
          if (entry.key is String &&
              !_known.contains(entry.key) &&
              (entry.key != 'time' || time == null) &&
              (entry.key != 'day' || day == null) &&
              (entry.key != 'repeat' || repeat == null) &&
              (entry.key != 'ticks' || ticks == null))
            entry.key as String: entry.value,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TaskEntry &&
      other.id == id &&
      jsonEncode(other.toPayload()) == jsonEncode(toPayload());

  @override
  int get hashCode => id.hashCode;
}

/// The task index on this device: every task record, the ones still owed to
/// the server, and how far into the account's record stream it has read.
///
/// Every change carries an `updatedAt`, the record's last-writer-wins key on
/// the server. Merging happens here, field by field, never on the server.
class TaskIndex extends ChangeNotifier {
  TaskIndex(this._store, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final LocalStore _store;
  final DateTime Function() _now;

  static const String _key = 'tasks.v1';

  final Map<String, TaskEntry> _entries = {};
  final Map<String, int> _updatedAt = {};

  /// Deleted records not yet acknowledged, by id, with when they went.
  final Map<String, int> _stones = {};
  final Set<String> _dirty = {};
  int _cursor = 0;
  bool _scanned = false;

  Iterable<TaskEntry> get entries => _entries.values;
  TaskEntry? byId(String id) => _entries[id];

  /// The last record seq read from the server.
  int get cursor => _cursor;

  /// Whether every note has been read once. After that only changed ones are.
  bool get scanned => _scanned;

  void markScanned() {
    if (_scanned) return;
    _scanned = true;
    _save();
  }

  int _stamp() => _now().millisecondsSinceEpoch;

  int _lastAdded = 0;

  /// The [TaskEntry.addedAt] for a task met now: now, or one past the last
  /// handed out if the clock has not moved past it, so tasks met together
  /// keep the order they were met in and each later one comes after.
  int _nextAdded() {
    final now = _stamp();
    return _lastAdded = now > _lastAdded ? now : _lastAdded + 1;
  }

  void load() {
    final raw = _store.data[_key];
    if (raw is! Map) return;
    final cursor = raw['cursor'];
    _cursor = cursor is int ? cursor : 0;
    _scanned = raw['scanned'] == true;
    final entries = raw['entries'];
    if (entries is List) {
      for (final item in entries) {
        if (item is! Map) continue;
        final id = item['id'];
        final updatedAt = item['updatedAt'];
        if (id is! String || updatedAt is! int) continue;
        final entry = TaskEntry.fromPayload(id, item['payload']);
        if (entry == null) continue;
        _entries[id] = entry;
        _updatedAt[id] = updatedAt;
        if (item['dirty'] == true) _dirty.add(id);
      }
    }
    final mine = raw['mine'];
    if (mine is Map) {
      for (final tick in mine.entries) {
        if (tick.key is String && tick.value is int) {
          _mine[tick.key as String] = tick.value as int;
        }
      }
    }
    final stones = raw['stones'];
    if (stones is Map) {
      for (final stone in stones.entries) {
        if (stone.key is String && stone.value is int) {
          _stones[stone.key as String] = stone.value as int;
          _dirty.add(stone.key as String);
        }
      }
    }
  }

  bool _held = false;
  bool _pending = false;

  /// Defers the file write until [release], so a pull of many records writes
  /// once instead of once per record. Listeners are still told of each change.
  void hold() => _held = true;

  void release() {
    _held = false;
    if (_pending) _persist();
  }

  void _save() {
    if (_held) {
      _pending = true;
    } else {
      _persist();
    }
    notifyListeners();
  }

  void _persist() {
    _pending = false;
    _store.put(_key, {
      'cursor': _cursor,
      'scanned': _scanned,
      'entries': [
        for (final entry in _entries.values)
          {
            'id': entry.id,
            'updatedAt': _updatedAt[entry.id],
            if (_dirty.contains(entry.id)) 'dirty': true,
            'payload': entry.toPayload(),
          },
      ],
      'stones': _stones,
      if (_mine.isNotEmpty) 'mine': _mine,
    });
  }

  /// The next `updatedAt` for [id]: now, or one past the last if the clock
  /// has not moved on, so a local change always outranks what it replaces.
  int _nextUpdate(String id) {
    final now = _stamp();
    final last = _updatedAt[id] ?? 0;
    return now > last ? now : last + 1;
  }

  void _write(TaskEntry entry) {
    _updatedAt[entry.id] = _nextUpdate(entry.id);
    _entries[entry.id] = entry;
    _stones.remove(entry.id);
    _dirty.add(entry.id);
  }

  void _delete(String id) {
    if (_entries.remove(id) == null) return;
    if (id.startsWith(localTaskIdPrefix)) {
      _updatedAt.remove(id);
      _dirty.remove(id);
      return;
    }
    _stones[id] = _nextUpdate(id);
    _updatedAt.remove(id);
    _dirty.add(id);
  }

  /// Records a local change to one task.
  void update(TaskEntry entry) {
    _write(entry);
    _save();
  }

  /// Brings a note's tasks into line with its text.
  ///
  /// Each record of the note is found by its anchor, and waits while that
  /// names a character another device wrote that has not arrived. One of
  /// this device's own the document does not hold is gone for good, as when
  /// another device's copy of the note won its seed. One whose anchor went
  /// with its line looks for an unclaimed line with the same words, since an
  /// edit that rewrote a stretch of the note takes every anchor in it along,
  /// and moves to that line's record; failing that it is deleted. Two that
  /// land on one line (two devices met it before either saw the other's
  /// record) become the older, with both histories merged in. A checklist
  /// line nobody has a record for joins the end of the list, in the order
  /// the lines read. A line ticked or unticked in the note stamps or clears
  /// when it was done.
  ///
  /// A record whose line is still in the note but drawn as code is left as
  /// it is, date, reminder and all, and shows nowhere, since [taskLines]
  /// does not read its line: it comes back when the line leaves the code,
  /// as when a fence typed above a list is closed. Deleting it instead would
  /// lose its details to a fence left open for a moment, and an older build,
  /// which reads the line as a task, would only make it again. A line in
  /// code gets no record of its own.
  void reconcileNote(
    String noteId,
    NoteDoc doc, {
    required String Function(String anchor) idFor,
  }) {
    final now = _stamp();
    final text = doc.text;
    final (tasks: lines, :inCode) = readTaskLines(text);
    final digests = [
      for (final line in lines)
        wordsDigest(text.substring(line.textStart, line.end)),
    ];
    final claimed = <int, TaskEntry>{};
    final orphans = <TaskEntry>[];
    var changed = false;

    final mine = _entries.values.where((e) => e.noteId == noteId).toList()
      ..sort((a, b) {
        final byAdded = a.addedAt.compareTo(b.addedAt);
        return byAdded != 0 ? byAdded : a.id.compareTo(b.id);
      });
    for (final entry in mine) {
      final anchor = parseAnchor(entry.anchor);
      if (anchor != null &&
          !doc.knows(anchor) &&
          anchor.id!.replica != doc.replica) {
        continue;
      }
      final index = taskLineIndex(doc, lines, entry.anchor);
      if (index < 0) {
        if (taskLineIndex(doc, inCode, entry.anchor) < 0) orphans.add(entry);
        continue;
      }
      final holder = claimed[index];
      if (holder != null) {
        claimed[index] = holder.merge(entry);
        _delete(entry.id);
        changed = true;
        continue;
      }
      claimed[index] = entry;
    }

    final codeDigests = {
      for (final line in inCode)
        wordsDigest(text.substring(line.textStart, line.end)),
    };
    for (final orphan in orphans) {
      final index = [for (var i = 0; i < lines.length; i++) i].firstWhere(
        (i) => !claimed.containsKey(i) && digests[i] == orphan.words.v,
        orElse: () => -1,
      );
      // An edit that rewrote its line into code, such as a fence and the
      // list under it pasted over the list in one go: it waits there too,
      // and finds its line by its words once the line is out again.
      if (index < 0 && codeDigests.contains(orphan.words.v)) continue;
      _delete(orphan.id);
      changed = true;
      if (index < 0) continue;
      final anchor = anchorKey(doc, lines[index]);
      claimed[index] = orphan.movedTo(
        id: idFor(anchor),
        anchor: anchor,
        words: orphan.words,
      );
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final current = claimed[i];
      if (current == null) {
        if (line.done) continue;
        final anchor = anchorKey(doc, line);
        _write(
          TaskEntry(
            id: idFor(anchor),
            noteId: noteId,
            anchor: anchor,
            words: Stamped(digests[i], now),
            addedAt: _nextAdded(),
          ),
        );
        changed = true;
        continue;
      }
      var next = current;
      if (!line.done) _mine.remove(current.id);
      if (current.repeating != null) {
        next = line.done
            ? _tickedInText(current, now)
            : _untickedInText(current, now);
      }
      if (line.done != (next.doneAt.v != null)) {
        next = next.copyWith(doneAt: Stamped(line.done ? now : null, now));
      }
      if (digests[i] != current.words.v) {
        next = next.copyWith(words: Stamped(digests[i], now));
      }
      if (next != _entries[current.id]) {
        _write(next);
        changed = true;
      }
    }
    if (changed) _save();
  }

  /// Repeating tasks whose box was ticked in their note and that have moved
  /// on to their next date, so the box goes back to empty; see
  /// [takeRepeatResets].
  final Set<String> _repeatResets = {};

  /// Ticks that came in done from elsewhere (an older build, most often)
  /// and were taken here, by task, with the moment: the box goes back to
  /// empty only once the server has applied this device's record, so two
  /// devices never both rewrite it. See [acknowledge] and [applyRemote].
  final Map<String, int> _awaitingPush = {};

  /// The ticks this device took from a note, by task, with their moment:
  /// only the device that took a tick empties its box, as two devices
  /// emptying one box leave two. Kept until the box is seen empty.
  final Map<String, int> _mine = {};

  /// The repeating tasks ticked in their note since the last call, whose
  /// box now waits to be emptied: their tick is recorded and their date has
  /// moved on.
  Set<String> takeRepeatResets(bool Function(String id) can) {
    final out = _repeatResets.where(can).toSet();
    _repeatResets.removeAll(out);
    return out;
  }

  /// [entry], a repeating task whose line is ticked: a tick in the note,
  /// from this device's editor, Kapy AI, an MCP client or an older build,
  /// counts as ticking the task. Taken once, by the moment it was ticked:
  /// a tick whose moment is already recorded was taken before, here or on
  /// another device, whose record says so.
  ///
  /// A tick with no moment yet was made here, and its box empties at once.
  /// One that came with a moment was made elsewhere, and waits for this
  /// device's record to reach the server first.
  TaskEntry _tickedInText(TaskEntry entry, int now) {
    final at = entry.doneAt.v;
    if (at != null && entry.ticks.values.contains(at)) {
      final days = takenDays(entry.ticks);
      final own = entry.placedDay;
      final movedOn = own != null && days.isNotEmpty && own.isAfter(days.last);
      if (movedOn &&
          _mine[entry.id] == at &&
          !_awaitingPush.containsKey(entry.id)) {
        _repeatResets.add(entry.id);
      }
      return entry;
    }
    final moment = at ?? now;
    final ticked = entry.tickRepeat(at: moment, today: _now(), stamp: now);
    if (!ticked.last) {
      _mine[entry.id] = moment;
      if (at == null) {
        _repeatResets.add(entry.id);
      } else {
        _awaitingPush[entry.id] = moment;
      }
    }
    return ticked.entry.copyWith(doneAt: Stamped(moment, now));
  }

  /// [entry], a repeating task whose line is empty. One that finished on
  /// its last date and was unticked in the note is open again on that
  /// date, so the tick that finished it is undone; a box emptied after the
  /// task moved on leaves its tick alone.
  TaskEntry _untickedInText(TaskEntry entry, int now) {
    final at = entry.doneAt.v;
    final own = entry.placedDay;
    if (at == null || own == null) return entry;
    final day = [
      for (final e in entry.ticks.entries)
        if (e.value == at) e.key,
    ];
    if (day.isEmpty || own.isAfter(dayOfKey(day.single)!)) return entry;
    return entry.copyWith(ticks: {...entry.ticks, day.single: -now});
  }

  /// Brings the tasks of every note whose document changed since the last
  /// call into line with it, and of every note on the first, oldest note
  /// first, as Tasks orders notes. A note that is gone, or keeps no
  /// document, loses its tasks.
  void reconcileDocs(
    DocStore docs, {
    required bool Function(String noteId) noteIsLive,
    required String Function(String noteId, String anchor) idFor,
  }) {
    final changed = _scanned
        ? docs.takeChanged()
        : {...docs.takeChanged(), for (final r in docs.records) r.noteId};
    final created = {
      for (final noteId in changed)
        noteId: docs.get(noteId)?.doc.createdAt?.millisecondsSinceEpoch ?? 0,
    };
    final ordered = changed.toList()
      ..sort((a, b) {
        final byCreated = created[a]!.compareTo(created[b]!);
        return byCreated != 0 ? byCreated : a.compareTo(b);
      });
    for (final noteId in ordered) {
      final record = docs.get(noteId);
      if (record == null || !noteIsLive(noteId)) {
        forgetNote(noteId);
      } else {
        reconcileNote(
          noteId,
          record.doc,
          idFor: (anchor) => idFor(noteId, anchor),
        );
      }
    }
    markScanned();
  }

  /// Moves every task whose id is not the one [idFor] gives its line onto
  /// that id, state and all: for the first pass after signing in, when the
  /// ids this device minted on its own give way to the account's. The old
  /// ids go without a stone, since the server never had them.
  void rekey(String Function(String noteId, String anchor) idFor) {
    var changed = false;
    for (final entry in _entries.values.toList()) {
      final id = idFor(entry.noteId, entry.anchor);
      if (id == entry.id) continue;
      _entries.remove(entry.id);
      _updatedAt.remove(entry.id);
      _dirty.remove(entry.id);
      if (_mine.remove(entry.id) case final at?) _mine[id] = at;
      if (_awaitingPush.remove(entry.id) case final at?) _awaitingPush[id] = at;
      final moved = entry.movedTo(
        id: id,
        anchor: entry.anchor,
        words: entry.words,
      );
      final existing = _entries[id];
      _write(existing == null ? moved : existing.merge(moved));
      changed = true;
    }
    if (changed) _save();
  }

  /// Every task of a note that is gone.
  void forgetNote(String noteId) {
    final ids = [
      for (final entry in _entries.values)
        if (entry.noteId == noteId) entry.id,
    ];
    if (ids.isEmpty) return;
    ids.forEach(_delete);
    _save();
  }

  // -------------------------------------------------------------------------
  // Sync

  /// What the server has not been told, live and deleted, each with the
  /// `updatedAt` to send.
  List<({String id, int updatedAt, TaskEntry? entry})> get owed => [
    for (final id in _dirty)
      (
        id: id,
        updatedAt: _entries.containsKey(id) ? _updatedAt[id]! : _stones[id]!,
        entry: _entries[id],
      ),
  ];

  /// The server took [id] as sent at [updatedAt]. Anything changed since
  /// stays owed.
  void acknowledge(String id, int updatedAt) {
    final current = _entries.containsKey(id) ? _updatedAt[id] : _stones[id];
    if (current != updatedAt) return;
    _dirty.remove(id);
    _stones.remove(id);
    if (_awaitingPush.remove(id) != null) _repeatResets.add(id);
    _save();
  }

  /// A live record as the server holds it, from a pull or a lost push.
  void applyRemote(TaskEntry remote, int updatedAt) {
    final id = remote.id;
    final stone = _stones[id];
    if (stone != null && _dirty.contains(id) && stone > updatedAt) return;
    final local = _entries[id];
    final awaited = _awaitingPush[id];
    if (awaited != null && remote.ticks.values.contains(awaited)) {
      _awaitingPush.remove(id);
      _mine.remove(id);
    }
    if (local == null || !_dirty.contains(id)) {
      final merged = local == null ? remote : remote.merge(local);
      _entries[id] = merged;
      _stones.remove(id);
      if (merged == remote) {
        _updatedAt[id] = updatedAt;
        _dirty.remove(id);
      } else {
        _updatedAt[id] = updatedAt + 1;
        _dirty.add(id);
      }
    } else {
      _entries[id] = local.merge(remote);
      final mine = _updatedAt[id]!;
      _updatedAt[id] = mine > updatedAt ? mine : updatedAt + 1;
    }
    _save();
  }

  /// A deleted record as the server holds it. A newer local change survives
  /// it and goes up again. One this index never held, a tag record's say,
  /// changes nothing.
  void applyRemoteDelete(String id, int updatedAt) {
    if (!_entries.containsKey(id) && !_stones.containsKey(id)) return;
    if (_dirty.contains(id) && (_updatedAt[id] ?? _stones[id]!) > updatedAt) {
      return;
    }
    _entries.remove(id);
    _updatedAt.remove(id);
    _stones.remove(id);
    _dirty.remove(id);
    _save();
  }

  void recordCursor(int cursor) {
    if (cursor == _cursor) return;
    _cursor = cursor;
    _save();
  }

  /// Drops everything: the records belong to the account signed out of.
  void clear() {
    _entries.clear();
    _updatedAt.clear();
    _stones.clear();
    _dirty.clear();
    _repeatResets.clear();
    _awaitingPush.clear();
    _mine.clear();
    _cursor = 0;
    _scanned = false;
    _save();
  }
}

/// Where a task is on the calendar, for an Undo: its time, or the day it
/// sits on with no hour, and how it repeats. See [TaskEntry.placedBackAt].
@immutable
class TaskPlace {
  const TaskPlace({this.time, this.day, this.repeat});

  /// [entry]'s place: its time, its day only while it has no hour
  /// ([TaskEntry.onDay]), and its repeat.
  TaskPlace.of(TaskEntry entry)
    : time = entry.time.v,
      day = entry.onDay,
      repeat = entry.repeat.v;

  final TaskTime? time;

  /// The day it sat on with no hour; null when it had a time or no date.
  final DateTime? day;
  final TaskRepeat? repeat;

  @override
  bool operator ==(Object other) =>
      other is TaskPlace &&
      other.time == time &&
      other.day == day &&
      other.repeat == repeat;

  @override
  int get hashCode => Object.hash(time, day, repeat);
}
