import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'local_store.dart';
import 'record_book.dart';
import 'stamped.dart';

/// The longest a day may be: `YYYY-MM-DD`, ten characters.
const int noteDayMaxChars = 10;

/// Minutes in a day: a time of day is a minute after midnight below it.
const int minutesInDay = 1440;

/// The most note-day records an account holds. Mirrors `DAY_RECORDS_MAX` in
/// `packages/contract/src/days.ts`.
const int noteDayRecordsMax = 20000;

/// The largest stamp a record may carry: JavaScript's largest safe integer,
/// where the contract's integers stop.
const int _stampMax = 9007199254740991;

/// One past [at], short of [_stampMax].
int _past(int at) => at < _stampMax ? at + 1 : _stampMax;

/// [raw] as a stamp a device could have written, or null.
Stamped<T>? _stamped<T>(Object? raw) {
  final stamped = Stamped.fromJson<T>(raw);
  if (stamped == null || stamped.at < 0 || stamped.at > _stampMax) return null;
  return stamped;
}

final RegExp _dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// A calendar date as the record holds it: `YYYY-MM-DD`, in the person's own
/// time, never an instant. The date the person sees is the date stored.
String dayKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// [key] as the day it names, or null when it is not one: a date the
/// calendar has, so never 30 February, which would roll on into March.
DateTime? dayOfKey(String key) {
  if (key.length != noteDayMaxChars || !_dayPattern.hasMatch(key)) return null;
  final parsed = DateTime.tryParse(key);
  if (parsed == null) return null;
  final day = DateTime(parsed.year, parsed.month, parsed.day);
  return dayKey(day) == key ? day : null;
}

/// A note's time on its own day: minutes after midnight, in the person's own
/// time like the day, and whether it reminds. Mirrors `NoteTime` in
/// packages/contract.
@immutable
class NoteTime {
  const NoteTime(this.minute, {required this.alert});

  /// Minutes after midnight, 0 to 1439.
  final int minute;

  /// Whether a notification goes off at the time. A time without one still
  /// shows everywhere a time does.
  final bool alert;

  Map<String, Object?> toJson() => {'minute': minute, 'alert': alert};

  /// Null for anything but a minute inside a day and whether it reminds.
  static NoteTime? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final minute = raw['minute'];
    final alert = raw['alert'];
    if (minute is! int || minute < 0 || minute >= minutesInDay) return null;
    return alert is bool ? NoteTime(minute, alert: alert) : null;
  }

  @override
  bool operator ==(Object other) =>
      other is NoteTime && other.minute == minute && other.alert == alert;

  @override
  int get hashCode => Object.hash(minute, alert);
}

/// The longest a meeting's calendar or event id may be. Mirrors
/// `MEETING_ID_MAX` in packages/contract/src/days.ts.
const int meetingIdMax = 160;

/// The longest a meeting's title may be, cut to before it is written.
/// Mirrors `MEETING_TITLE_MAX`.
const int meetingTitleMax = 80;

/// The most people a meeting copies: its first this many. Mirrors
/// `MEETING_PEOPLE_MAX`.
const int meetingPeopleMax = 8;

/// The longest a person's name may be, cut to before it is written. Mirrors
/// `MEETING_PERSON_NAME_MAX`.
const int meetingPersonNameMax = 32;

/// The longest a person's email may be. Mirrors `MEETING_PERSON_EMAIL_MAX`.
const int meetingPersonEmailMax = 80;

/// The most note-meeting records an account holds live. Mirrors
/// `MEETING_RECORDS_MAX`.
const int meetingRecordsMax = 20000;

/// Printable ASCII without a quote or a backslash: what an id and an email
/// may hold.
final RegExp _plainAscii = RegExp(r'^[\x20\x21\x23-\x5B\x5D-\x7E]*$');

bool _plain(String text, int max) =>
    text.length <= max && _plainAscii.hasMatch(text);

final RegExp _control = RegExp(r'\p{Cc}', unicode: true);

bool _high(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
bool _low(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

/// Whether [text] fits [max] and holds no control character and no lone
/// surrogate: a line of a meeting's text as the contract takes it.
bool _line(String text, int max) {
  if (text.length > max || _control.hasMatch(text)) return false;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (_high(unit)) {
      if (i + 1 >= text.length || !_low(text.codeUnitAt(i + 1))) return false;
      i++;
    } else if (_low(unit)) {
      return false;
    }
  }
  return true;
}

/// [text] as a line the contract takes: control characters and lone
/// surrogates stripped, then cut to [max] without splitting a pair.
String _toLine(String text, int max) {
  final kept = StringBuffer();
  final stripped = text.replaceAll(_control, '');
  for (var i = 0; i < stripped.length; i++) {
    final unit = stripped.codeUnitAt(i);
    if (_high(unit)) {
      if (i + 1 < stripped.length && _low(stripped.codeUnitAt(i + 1))) {
        if (kept.length + 2 > max) break;
        kept.writeCharCode(unit);
        kept.writeCharCode(stripped.codeUnitAt(++i));
      }
    } else if (!_low(unit)) {
      if (kept.length + 1 > max) break;
      kept.writeCharCode(unit);
    }
  }
  return kept.toString();
}

/// Where a meeting came from: the computer's own calendars, Google Calendar,
/// Outlook, or a phone's own calendar ([device], Android's calendar
/// provider). A [device] meeting's ids mean nothing anywhere else, so only
/// the phone that linked it opens the event; every other device shows its
/// saved title, time and people.
enum MeetingSource { apple, google, microsoft, device }

/// Someone at a meeting: a name, an email or both.
@immutable
class MeetingPerson {
  const MeetingPerson({required this.name, required this.email});

  final String name;
  final String email;

  Map<String, Object?> toJson() => {'name': name, 'email': email};

  static MeetingPerson? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final email = raw['email'];
    if (name is! String || email is! String) return null;
    if (!_line(name, meetingPersonNameMax) ||
        !_plain(email, meetingPersonEmailMax) ||
        (name.isEmpty && email.isEmpty)) {
      return null;
    }
    return MeetingPerson(name: name, email: email);
  }

  /// As the contract takes it: the name stripped and cut, or null when the
  /// email is not plain ASCII within its cap, or nothing is left.
  MeetingPerson? trimmed() {
    if (!_plain(email, meetingPersonEmailMax)) return null;
    final name = _toLine(this.name, meetingPersonNameMax);
    if (name.isEmpty && email.isEmpty) return null;
    return MeetingPerson(name: name, email: email);
  }
}

/// The calendar event a meeting note was made from: which event it is, and a
/// copy of its title, time and people taken when the note was made, so a
/// device without that calendar still shows the meeting's line. Mirrors
/// `Meeting` in packages/contract/src/days.ts.
@immutable
class NoteMeeting {
  const NoteMeeting({
    required this.source,
    required this.calendar,
    required this.event,
    required this.title,
    required this.start,
    required this.end,
    this.occurrence,
    this.allDay = false,
    this.people = const [],
  });

  final MeetingSource source;

  /// The calendar's and the event's ids in [source].
  final String calendar;
  final String event;

  /// The start of the repeating meeting's date this note is for, epoch
  /// milliseconds; null for a meeting that doesn't repeat.
  final int? occurrence;
  final String title;

  /// Real instants, epoch milliseconds: a meeting happens at one moment for
  /// everyone. An all-day meeting has dates instead, written as whole UTC
  /// days: [start] is 00:00 UTC of its first day, [end] 00:00 UTC of the day
  /// after its last and [occurrence] 00:00 UTC of its date, so every device
  /// reads the same dates. Whoever makes one converts the calendar's local
  /// dates to that before writing.
  final int start;
  final int end;
  final bool allDay;
  final List<MeetingPerson> people;

  Map<String, Object?> toJson() => {
    'source': source.name,
    'calendar': calendar,
    'event': event,
    'occurrence': occurrence,
    'title': title,
    'start': start,
    'end': end,
    'allDay': allDay,
    'people': [for (final person in people) person.toJson()],
  };

  static bool _instant(Object? v) => v is int && v >= 0 && v <= _stampMax;

  static const _utcDay = Duration.millisecondsPerDay;

  /// Whether an all-day meeting sits on whole UTC days, as the contract asks.
  static bool _wholeDays(bool allDay, int start, int end, int? occurrence) =>
      !allDay ||
      (start % _utcDay == 0 &&
          end % _utcDay == 0 &&
          end > start &&
          (occurrence == null || occurrence % _utcDay == 0));

  /// Null for anything the contract would refuse.
  static NoteMeeting? fromJson(Object? raw) {
    if (raw is! Map || !raw.containsKey('occurrence')) return null;
    final source = MeetingSource.values
        .where((source) => source.name == raw['source'])
        .firstOrNull;
    final calendar = raw['calendar'];
    final event = raw['event'];
    final occurrence = raw['occurrence'];
    final title = raw['title'];
    final start = raw['start'];
    final end = raw['end'];
    final allDay = raw['allDay'];
    final people = raw['people'];
    if (source == null ||
        calendar is! String ||
        event is! String ||
        title is! String ||
        start is! int ||
        end is! int ||
        allDay is! bool ||
        people is! List ||
        (occurrence != null && !_instant(occurrence)) ||
        !_instant(start) ||
        !_instant(end) ||
        end < start ||
        !_wholeDays(allDay, start, end, occurrence as int?) ||
        calendar.isEmpty ||
        event.isEmpty ||
        !_plain(calendar, meetingIdMax) ||
        !_plain(event, meetingIdMax) ||
        !_line(title, meetingTitleMax) ||
        people.length > meetingPeopleMax) {
      return null;
    }
    final read = [for (final person in people) MeetingPerson.fromJson(person)];
    if (read.contains(null)) return null;
    return NoteMeeting(
      source: source,
      calendar: calendar,
      event: event,
      occurrence: occurrence,
      title: title,
      start: start,
      end: end,
      allDay: allDay,
      people: [for (final person in read) person!],
    );
  }

  /// As the contract takes it, to write: the title stripped and cut, people
  /// whose email is not plain ASCII left out and the first
  /// [meetingPeopleMax] kept. Null when an id is not plain ASCII within its
  /// cap, the meeting ends before it starts, or an all-day meeting is not on
  /// whole UTC days.
  NoteMeeting? trimmed() {
    if (calendar.isEmpty ||
        event.isEmpty ||
        !_plain(calendar, meetingIdMax) ||
        !_plain(event, meetingIdMax) ||
        !_instant(start) ||
        !_instant(end) ||
        end < start ||
        (occurrence != null && !_instant(occurrence)) ||
        !_wholeDays(allDay, start, end, occurrence)) {
      return null;
    }
    return NoteMeeting(
      source: source,
      calendar: calendar,
      event: event,
      occurrence: occurrence,
      title: _toLine(title, meetingTitleMax),
      start: start,
      end: end,
      allDay: allDay,
      people: [
        for (final person in people) ?person.trimmed(),
      ].take(meetingPeopleMax).toList(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NoteMeeting && jsonEncode(other) == jsonEncode(this);

  @override
  int get hashCode => jsonEncode(this).hashCode;
}

/// A meeting note's link to its event: a record of its own, so moving the
/// note's day, clearing it and giving it again never reach it. Mirrors
/// `NoteMeetingPayload` in packages/contract/src/days.ts.
@immutable
class NoteMeetingLink {
  const NoteMeetingLink({
    required this.noteId,
    required this.meeting,
    this.extra = const {},
  });

  static const String kind = 'noteMeeting';

  final String noteId;

  /// The meeting, or null once unlinked, a removal that keeps its stamp.
  /// Written stamp first: see [Stamped.toJsonStampFirst].
  final Stamped<NoteMeeting?> meeting;

  /// Fields a later build wrote, kept and written back untouched.
  final Map<String, Object?> extra;

  static const _known = {'kind', 'noteId', 'meeting'};

  /// The later link or unlink wins, the same whichever side merges.
  NoteMeetingLink merge(NoteMeetingLink other) => NoteMeetingLink(
    noteId: noteId,
    meeting: meeting.merge(other.meeting),
    extra: mergeExtra(extra, other.extra),
  );

  Map<String, Object?> toPayload() => {
    ...extra,
    'kind': kind,
    'noteId': noteId,
    'meeting': meeting.toJsonStampFirst((v) => v?.toJson()),
  };

  /// Null for a payload missing anything this build needs.
  static NoteMeetingLink? fromPayload(Object? raw) {
    if (raw is! Map) return null;
    final noteId = raw['noteId'];
    final meeting = _fieldOf(raw['meeting'], NoteMeeting.fromJson);
    if (noteId is! String || meeting == null) return null;
    return NoteMeetingLink(
      noteId: noteId,
      meeting: meeting,
      extra: extraOf(raw, _known),
    );
  }
}

/// A stamped field as a payload holds it, or null when it holds none this
/// build can read.
Stamped<T?>? _fieldOf<T>(Object? raw, T? Function(Object? v) read) {
  if (raw is! Map || !raw.containsKey('v')) return null;
  final at = raw['at'];
  final v = raw['v'];
  if (at is! int || at < 0 || at > _stampMax) return null;
  if (v == null) return Stamped(null, at);
  final value = read(v);
  return value == null ? null : Stamped(value, at);
}

/// A note's own day: the calendar date it was given. A note with no record of
/// its own sits on the day it was last edited, as it always has.
@immutable
class NoteDay {
  const NoteDay({
    required this.noteId,
    required this.day,
    this.time = const Stamped(null, 0),
    this.extra = const {},
  });

  static const String kind = 'noteDay';

  final String noteId;
  final Stamped<String> day;

  /// The note's time on [day]; null when it has none, and a stamp of 0 when
  /// it never had one, which the payload leaves out. Written stamp first:
  /// see [Stamped.toJsonStampFirst].
  final Stamped<NoteTime?> time;

  /// Fields a later build wrote, kept and written back untouched.
  final Map<String, Object?> extra;

  static const _known = {'kind', 'noteId', 'day'};

  /// The later day and the later time win, each on its own, the same
  /// whichever side merges.
  NoteDay merge(NoteDay other) => NoteDay(
    noteId: noteId,
    day: day.merge(other.day),
    time: time.merge(other.time),
    extra: mergeExtra(extra, other.extra),
  );

  Map<String, Object?> toPayload() => {
    ...extra,
    'kind': kind,
    'noteId': noteId,
    'day': day.toJson(),
    if (time.at != 0) 'time': time.toJsonStampFirst((v) => v?.toJson()),
  };

  /// Null for a payload missing anything this build needs, or for a day that
  /// is not a calendar date.
  static NoteDay? fromPayload(Object? raw) {
    if (raw is! Map) return null;
    final noteId = raw['noteId'];
    final day = _stamped<String>(raw['day']);
    if (noteId is! String || day == null || dayOfKey(day.v) == null) {
      return null;
    }
    // A time this build can't read stays in [extra], written back as it
    // came.
    final time = _fieldOf(raw['time'], NoteTime.fromJson);
    return NoteDay(
      noteId: noteId,
      day: day,
      time: time != null && time.at > 0 ? time : const Stamped(null, 0),
      extra: extraOf(raw, {..._known, if (time != null && time.at > 0) 'time'}),
    );
  }
}

/// The day each note was given, kept on this device signed in or not and
/// synced on the account's record stream beside the tasks, tags and folders,
/// as one record per note that has one (see `TaskSync`). The day is the
/// person's own: on a shared note each person keeps a record of their own.
///
/// A note with no record, or whose record is deleted, has no day of its own
/// and sits on its last-edit day. Clearing a day deletes the record.
class NoteDayStore extends ChangeNotifier {
  NoteDayStore(this._store, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final LocalStore _store;
  final DateTime Function() _now;

  static const String _key = 'noteDays.v1';

  /// Meeting links, kept beside the days under a key of their own, which a
  /// build from before them leaves alone.
  static const String _meetingsKey = 'noteMeetings.v1';

  /// Keyed by note id. A cleared day keeps its record, deleted, while that
  /// delete is ahead of this device's clock, so giving the note a day again
  /// is stamped past it (see [_letGo]).
  final _days = RecordBook<NoteDay>(
    keepDeleted: true,
    merge: (mine, theirs) => mine.merge(theirs),
    encode: (note) => note.toPayload(),
    decode: (noteId, raw) {
      final day = NoteDay.fromPayload(raw);
      return day?.noteId == noteId ? day : null;
    },
  );

  int _stamp() => _now().millisecondsSinceEpoch;

  /// [v] stamped [now], or just after [replaced] when this device's clock is
  /// behind it: a change made over a value outranks it, so a device with a
  /// slow clock can still give a note the same day as one with a fast clock.
  static Stamped<T> _over<T>(Stamped<T> replaced, T v, int now) =>
      Stamped(v, now > replaced.at ? now : _past(replaced.at));

  /// The day [noteId] was given, or null when it has none of its own.
  DateTime? dayOf(String noteId) {
    final slot = _days.slots[noteId];
    return slot == null || slot.deleted ? null : dayOfKey(slot.value.day.v);
  }

  /// Notes just made on a day other than today, with the day each was started
  /// from. A page left untouched writes neither the note's day nor a record;
  /// the first words do, through [settle].
  final Map<String, DateTime> _unwritten = {};

  /// The day [noteId] sits on: the one it was given, or until its first words
  /// give it one, the one a note just made was started from.
  DateTime? shownDayOf(String noteId) => _unwritten[noteId] ?? dayOf(noteId);

  /// The notes started on a day that is not yet written.
  Iterable<String> get unwrittenIds => _unwritten.keys;

  /// Starts [noteId], a note just made, on [day], for [shownDayOf] to say so.
  void startOn(String noteId, DateTime day) {
    if (_unwritten.containsKey(noteId)) return;
    _unwritten[noteId] = day;
    _tell();
  }

  /// Ends [noteId]'s start: with [write], its day is given as [setDay] gives
  /// one, and false comes back, the note staying on its own day, once the
  /// account holds [noteDayRecordsMax] of them. Without it the day is dropped.
  bool settle(String noteId, {required bool write}) {
    final day = _unwritten.remove(noteId);
    if (day == null) return true;
    if (write && setDay(noteId, day)) return true;
    _tell();
    return !write;
  }

  /// How many more notes may be given a day.
  int get room {
    final live = _days.slots.values.where((slot) => !slot.deleted).length;
    return live >= noteDayRecordsMax ? 0 : noteDayRecordsMax - live;
  }

  /// Whether a task in [noteId] waits for the note's day, which keeps it out
  /// of Tasks until then.
  bool taskWaits(String noteId, DateTime today) {
    final day = dayOf(noteId);
    return day != null &&
        day.isAfter(DateTime(today.year, today.month, today.day));
  }

  /// Gives [note]'s a day of its own. False, changing nothing, once the
  /// account holds [noteDayRecordsMax] of them. A time it has moves with it,
  /// at the same time of day.
  bool setDay(String noteId, DateTime day) => _put(noteId, day);

  NoteDay? _live(String noteId) {
    final slot = _days.slots[noteId];
    return slot == null || slot.deleted ? null : slot.value;
  }

  /// [noteId]'s time on its day, or null when it has none.
  NoteTime? timeOf(String noteId) => _live(noteId)?.time.v;

  /// Every time this device holds, by note: its day, its minute and whether
  /// it reminds.
  Iterable<({String noteId, DateTime day, int minute, bool alert})>
  get times sync* {
    for (final MapEntry(key: noteId, value: slot) in _days.slots.entries) {
      final time = slot.value.time.v;
      final day = dayOfKey(slot.value.day.v);
      if (slot.deleted || time == null || day == null) continue;
      yield (noteId: noteId, day: day, minute: time.minute, alert: time.alert);
    }
  }

  /// Gives [noteId] a time, [minute] on [day], reminding when [alert] is on,
  /// and moves the note to that day: a time belongs to the note's day. An
  /// undated note is given the day as its own. False, changing nothing, once
  /// the account holds [noteDayRecordsMax] days and this note has none.
  bool setTime(String noteId, DateTime day, int minute, {required bool alert}) {
    assert(minute >= 0 && minute < minutesInDay);
    return _put(noteId, day, time: (NoteTime(minute, alert: alert),));
  }

  /// Takes the time away and leaves the day. False, changing nothing, when
  /// there was none.
  bool clearTime(String noteId) {
    final held = _live(noteId);
    if (held == null || held.time.v == null) return false;
    return _put(noteId, dayOfKey(held.day.v)!, time: (null,));
  }

  /// [noteId] on [day], with [time] where given, in one write. A cleared day
  /// took its time with it, so a day given again starts without one, stamped
  /// past the clear like the day.
  bool _put(String noteId, DateTime day, {(NoteTime?,)? time}) {
    final wanted = dayKey(day);
    final slot = _days.slots[noteId];
    final held = slot == null || slot.deleted ? null : slot.value;
    if (held != null &&
        held.day.v == wanted &&
        (time == null || held.time.v == time.$1)) {
      return true;
    }
    if (held == null && room < 1) return false;
    _unwritten.remove(noteId);
    final now = _stamp();
    final stamped = switch (slot) {
      _ when held != null && held.day.v == wanted => held.day,
      null => Stamped(wanted, now),
      final slot when slot.deleted => Stamped(
        wanted,
        now > slot.updatedAt ? now : _past(slot.updatedAt),
      ),
      final slot => _over(slot.value.day, wanted, now),
    };
    final Stamped<NoteTime?> stampedTime = switch ((held?.time, time)) {
      (final kept, null) => kept ?? const Stamped(null, 0),
      (null, (null,)) => const Stamped(null, 0),
      (null, (final v,)) => Stamped(v, stamped.at),
      (final kept?, (final v,)) when kept.v == v => kept,
      (final kept?, (final v,)) => _over(kept, v, now),
    };
    _days.write(
      noteId,
      NoteDay(
        noteId: noteId,
        day: stamped,
        time: stampedTime,
        extra: slot?.value.extra ?? const {},
      ),
      now,
    );
    _changed();
    return true;
  }

  /// Each meeting note's link to its event, by note id: a record of its own,
  /// which no day edit reaches. A note deleted for good deletes it.
  final _meetings = RecordBook<NoteMeetingLink>(
    keepDeleted: false,
    merge: (mine, theirs) => mine.merge(theirs),
    encode: (link) => link.toPayload(),
    decode: (noteId, raw) {
      final link = NoteMeetingLink.fromPayload(raw);
      return link?.noteId == noteId ? link : null;
    },
  );

  /// The meeting [noteId] was made from, or null when it has none.
  NoteMeeting? meetingOf(String noteId) => _meetings.live(noteId)?.meeting.v;

  /// Links [noteId] to [meeting], trimmed to what the contract takes, or
  /// with null unlinks it. False, changing nothing, for a meeting whose ids
  /// can't be kept, or once the account holds [meetingRecordsMax] links and
  /// this note has none.
  bool setMeeting(String noteId, NoteMeeting? meeting) {
    final trimmed = meeting?.trimmed();
    if (meeting != null && trimmed == null) return false;
    final held = _meetings.live(noteId);
    if (held == null) {
      if (trimmed == null) return true;
      final live = _meetings.slots.values.where((slot) => !slot.deleted);
      if (live.length >= meetingRecordsMax) return false;
    }
    if (held != null && held.meeting.v == trimmed) return true;
    final now = _stamp();
    _meetings.write(
      noteId,
      NoteMeetingLink(
        noteId: noteId,
        meeting: held == null
            ? Stamped(trimmed, now)
            : _over(held.meeting, trimmed, now),
        extra: held?.extra ?? const {},
      ),
      now,
    );
    _changed();
    return true;
  }

  /// Takes the day away, so the note goes back to the day it was last edited.
  /// False, changing nothing, when it had no day of its own.
  bool clearDay(String noteId) {
    final slot = _days.slots[noteId];
    if (slot == null || slot.deleted) return false;
    _days.delete(noteId, _stamp());
    _changed();
    return true;
  }

  /// A note deleted for good takes its day and its meeting with it, and once
  /// the server has that, nothing of it stays: the note is never dated
  /// again.
  void forgetNote(String noteId) {
    final meeting = _meetings.slots[noteId];
    if (meeting != null && !meeting.deleted) {
      _meetings.delete(noteId, _stamp());
      _changed();
    }
    final slot = _days.slots[noteId];
    if (slot == null || (slot.deleted && slot.dirty)) return;
    if (slot.deleted) {
      _days.slots.remove(noteId);
      _save();
    } else {
      _days.delete(noteId, _stamp());
      _changed();
    }
  }

  /// A note the server never had takes its day and meeting with it, unsent.
  void dropNote(String noteId) {
    final day = _days.slots.remove(noteId);
    final meeting = _meetings.slots.remove(noteId);
    if (day != null || meeting != null) _changed();
  }

  /// Lets go of [noteId]'s record once it is a delete the server has and this
  /// device's clock has passed: a day given from then on outranks it by its
  /// own time.
  void _letGo(String noteId) {
    final slot = _days.slots[noteId];
    if (slot != null &&
        slot.deleted &&
        !slot.dirty &&
        slot.updatedAt < _stamp()) {
      _days.slots.remove(noteId);
    }
  }

  Future<bool>? _loading;

  /// Reads what this device holds, once. False when it held nothing yet,
  /// which a build from before days leaves behind; the record is written at
  /// once, so that is false only the first time.
  Future<bool> load() => _loading ??= _load();

  Future<bool> _load() async {
    await _store.load();
    final raw = _store.data[_key];
    if (raw is! Map) {
      _store.put(_key, _toJson());
      return false;
    }
    _days.load(raw['days']);
    _meetings.load(_store.data[_meetingsKey]);
    notifyListeners();
    return true;
  }

  Map<String, Object?> _toJson() => {'days': _days.toJson()};

  bool _held = false;
  bool _unsaved = false;
  bool _untold = false;

  /// Defers the file write and the telling until [release], so a pull of
  /// many records writes once and tells once.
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
    if (_held) return;
    _store.put(_key, _toJson());
    _store.put(_meetingsKey, _meetings.toJson());
  }

  void _changed() {
    _save();
    _tell();
  }

  void _tell() {
    if (_held) {
      _untold = true;
    } else {
      notifyListeners();
    }
  }

  // -------------------------------------------------------------------------
  // Sync

  /// The notes this device holds a day record for, cleared ones included.
  Iterable<String> get noteIds => _days.slots.keys;

  /// Whether the server is owed anything.
  bool get owes => _days.owes || _meetings.owes;

  /// What the server has not been told, dated and cleared.
  List<OwedRecord> get owed => _days.owed(NoteDay.kind);

  /// The server took the record as sent. Anything changed since stays owed.
  void acknowledge(OwedRecord record) {
    _days.acknowledge(record.key, record.updatedAt);
    _letGo(record.key);
    _save();
  }

  /// The notes this device holds a meeting link for.
  Iterable<String> get meetingNoteIds => _meetings.slots.keys;

  /// What the server has not been told of the meeting links, linked,
  /// unlinked and deleted.
  List<OwedRecord> get owedMeetings => _meetings.owed(NoteMeetingLink.kind);

  /// The server took the meeting record as sent.
  void acknowledgeMeeting(OwedRecord record) {
    _meetings.acknowledge(record.key, record.updatedAt);
    _save();
  }

  /// A live meeting link as the server holds it.
  void applyRemoteMeeting(NoteMeetingLink link, int updatedAt) {
    _meetings.applyRemote(link.noteId, link, updatedAt);
    _changed();
  }

  /// A deleted meeting record as the server holds it, by [noteId].
  void applyRemoteMeetingDelete(String noteId, int updatedAt) {
    if (_meetings.applyRemoteDelete(noteId, updatedAt)) _changed();
  }

  /// A live day as the server holds it.
  void applyRemote(NoteDay day, int updatedAt) {
    _days.applyRemote(day.noteId, day, updatedAt);
    _changed();
  }

  /// A deleted record as the server holds it: a day by [noteId] where the
  /// record id is known to be that note's. A newer local change survives it
  /// and goes up again.
  void applyRemoteDelete(String noteId, int updatedAt) {
    if (_days.applyRemoteDelete(noteId, updatedAt)) {
      _letGo(noteId);
      _changed();
    }
  }

  /// Signing out: the days stay, and everything live is owed to the next
  /// account, whose record ids are its own. A cleared day was this account's
  /// record, and goes.
  void forgetAccount() {
    _days.slots.removeWhere((_, slot) => slot.deleted);
    _days.forgetAccount();
    _meetings.forgetAccount();
    _save();
  }

  /// Drops everything, for notes let go of on signing in as someone else.
  void clear() {
    _days.slots.clear();
    _meetings.slots.clear();
    _changed();
  }
}
