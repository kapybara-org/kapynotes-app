import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/region_time.dart';
import '../data/note_days.dart';

/// How many reminders the system holds at once: the next sixty still ahead.
/// Under iOS's limit of 64 pending requests with room, and the same window on
/// every platform. One further out is handed over once it enters the window,
/// at the next start, resume or sync.
const int reminderWindow = 60;

/// How far back a reminder this device never showed still shows when the
/// app starts, late, where nothing held it while the app was closed (Linux,
/// and Windows while the app keeps the schedule itself).
const Duration lateReminderReach = Duration(hours: 12);

/// The most dates of one repeating task held at once, so a daily task
/// can't take the window: a week and a day of them, topped up on every pass.
const int repeatReminders = 8;

/// What a reminder from a hidden note says in place of its name and words.
const String hiddenReminderTitle = 'Reminder';
const String hiddenReminderBody = 'From a hidden note';

/// What a reminder reminds of: a note's time, a task's, or a meeting
/// (MeetingReminders), which lives in memory alone and has no note.
enum ReminderKind { note, task, meeting }

/// One reminder: what it reminds of, when on the person's own clock, and the
/// words its notification shows.
@immutable
class Reminder {
  const Reminder({
    required this.kind,
    required this.recordId,
    required this.noteId,
    required this.day,
    required this.minute,
    required this.title,
    required this.body,
    this.repeats = false,
    this.immediate = false,
  });

  final ReminderKind kind;

  /// The record it comes from: the note's id for a note's reminder, the task
  /// record's id for a task's time.
  final String recordId;

  /// The note it opens: the note itself, or the one the task lives in.
  /// Empty for a meeting, whose note the meeting note flow finds or starts.
  final String noteId;

  /// The calendar day and the minute of it, in the person's own time wherever
  /// they are: 10:00 stays 10:00 after a flight.
  final DateTime day;
  final int minute;

  final String title;
  final String body;

  /// One date of a repeating task's: each date is a reminder of its own,
  /// so a tick or Skip cancels that date alone.
  final bool repeats;

  /// A meeting's reminder found after it was due, which shows as soon as it
  /// is read rather than at its time. Never written down.
  final bool immediate;

  /// The system's id for it, the same on every pass and every device, so a
  /// pass replaces or cancels what an earlier one handed over.
  int get id =>
      reminderId(kind, repeats ? '$recordId:${dayKey(day)}' : recordId);

  /// This one going off, at this day and minute. A reminder moved to another
  /// time is another going off, and shows again.
  String get key => '${kind.name}:$recordId@${dayKey(day)}+$minute';

  /// Its time of day as a clock writes it, whatever the zone.
  DateTime get wallClock =>
      DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);

  /// The body of one shown after its time: "Was due at 10:00 · …".
  String get lateBody {
    final due = 'Was due at ${clockTime(wallClock)}';
    return body.isEmpty ? due : '$due · $body';
  }

  ReminderTap get tap => ReminderTap(kind, recordId: recordId, noteId: noteId);

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'id': recordId,
    'note': noteId,
    'day': dayKey(day),
    'minute': minute,
    'title': title,
    'body': body,
    if (repeats) 'repeats': true,
  };

  /// Null for anything this build did not write.
  static Reminder? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = ReminderKind.values.asNameMap()[raw['kind']];
    final recordId = raw['id'];
    final noteId = raw['note'];
    final key = raw['day'];
    final day = key is String ? dayOfKey(key) : null;
    final minute = raw['minute'];
    final title = raw['title'];
    final body = raw['body'];
    final repeats = raw['repeats'] ?? false;
    if (kind == null ||
        repeats is! bool ||
        recordId is! String ||
        noteId is! String ||
        day == null ||
        minute is! int ||
        minute < 0 ||
        minute >= minutesInDay ||
        title is! String ||
        body is! String) {
      return null;
    }
    return Reminder(
      kind: kind,
      recordId: recordId,
      noteId: noteId,
      day: day,
      minute: minute,
      title: title,
      body: body,
      repeats: repeats,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Reminder &&
      other.key == key &&
      other.repeats == repeats &&
      other.immediate == immediate &&
      other.noteId == noteId &&
      other.title == title &&
      other.body == body;

  @override
  int get hashCode => Object.hash(key, repeats, immediate, noteId, title, body);
}

/// [kind] and [recordId] as a notification id: FNV-1a over both, kept to 31
/// bits so every platform takes it as a positive 32-bit integer.
int reminderId(ReminderKind kind, String recordId) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode('${kind.name}:$recordId')) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

/// Where a tap on a reminder goes: the note, or the task in Tasks.
@immutable
class ReminderTap {
  const ReminderTap(this.kind, {required this.recordId, required this.noteId});

  final ReminderKind kind;
  final String recordId;
  final String noteId;

  /// What the notification carries. [at] and [exact] change whenever the
  /// system has to be handed it again: a new zone moves the instant, and
  /// Android granting alarm access makes it exact. A tap reads neither.
  String payload({required DateTime at, required bool exact}) => jsonEncode({
    'kind': kind.name,
    'id': recordId,
    'note': noteId,
    'at': at.millisecondsSinceEpoch,
    'exact': exact,
  });

  /// Null for a payload this build did not write, an older or another
  /// notification's included: a tap on it opens the app and nothing more.
  static ReminderTap? parse(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    final Object? raw;
    try {
      raw = jsonDecode(payload);
    } on FormatException {
      return null;
    }
    if (raw is! Map) return null;
    final kind = ReminderKind.values.asNameMap()[raw['kind']];
    final recordId = raw['id'];
    final noteId = raw['note'];
    if (kind == null || recordId is! String || noteId is! String) return null;
    return ReminderTap(kind, recordId: recordId, noteId: noteId);
  }

  @override
  bool operator ==(Object other) =>
      other is ReminderTap &&
      other.kind == kind &&
      other.recordId == recordId &&
      other.noteId == noteId;

  @override
  int get hashCode => Object.hash(kind, recordId, noteId);
}

/// Taps on reminders, held until something opens them: a tap can arrive
/// before there is a window to open it in, on a cold start.
class ReminderTaps extends ChangeNotifier {
  ReminderTap? _pending;

  ReminderTap? get pending => _pending;

  /// A tapped notification's payload. Anything not a reminder's is ignored.
  void offer(String? payload) {
    final tap = ReminderTap.parse(payload);
    if (tap == null) return;
    _pending = tap;
    notifyListeners();
  }

  /// Takes the waiting tap, so it is opened once.
  ReminderTap? take() {
    final tap = _pending;
    _pending = null;
    return tap;
  }
}
