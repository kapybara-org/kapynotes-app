import 'dart:convert';

import 'calendar_model.dart';

/// [events] with each event that more than one calendar holds once.
///
/// Two events are the same when their calendars give them the same
/// [CalendarEvent.sharedId] and they are the same occurrence: the start the
/// series gave it, or for one that doesn't repeat, its start. An event with
/// no shared id is never folded by it, and neither are two events that only
/// look alike: two meetings at the same hour with the same title stay two.
///
/// The one exception is [sameOutlook]: Exchange gives the device's own
/// calendars ids of its own, so an Outlook account that is both on the
/// device and connected here can't be matched by id. An event on the device
/// is the connected account's copy when [sameOutlook] says the two come from
/// the same account, neither was matched by id, and their title, start, end
/// and all-day are the same, with no different organizer. They pair one to
/// one, so two meetings alike in all of that still show as two.
///
/// Of the copies, the one from an account connected here stands for the
/// rest: its ids name it on every device with that account, where the
/// device's own ids name it on that device alone. The others go in its
/// [CalendarEvent.copies], so whatever was linked to any of them still finds
/// it. Each stays where the first of its copies was.
///
/// [moves] holds the events moved from here whose other copies may not have
/// caught up yet: a copy still at the old start folds into the moved one,
/// which stands for it.
List<CalendarEvent> oneOfEach(
  List<CalendarEvent> events, {
  bool Function(CalendarEvent onDevice, CalendarEvent outlook)? sameOutlook,
  CalendarMoves? moves,
}) {
  final slots = <List<CalendarEvent>>[];
  final byMatch = <String, List<CalendarEvent>>{};
  final behind = <CalendarEvent>{};
  for (final event in events) {
    var match = _matchOf(event);
    final moved = match == null ? null : moves?._to[match];
    if (moved != null) {
      match = moved;
      behind.add(event);
    }
    final slot = match == null ? null : byMatch[match];
    if (slot != null) {
      slot.add(event);
      continue;
    }
    final fresh = [event];
    slots.add(fresh);
    if (match != null) byMatch[match] = fresh;
  }
  var folded = slots.length < events.length;
  if (sameOutlook != null) {
    final outlook = <String, List<List<CalendarEvent>>>{};
    for (final slot in slots) {
      if (slot.length == 1 && slot.single.kind == CalendarKind.outlook) {
        (outlook[_lookOf(slot.single)] ??= []).add(slot);
      }
    }
    if (outlook.isNotEmpty) {
      final paired = <List<CalendarEvent>>{};
      for (final slot in slots) {
        if (slot.length != 1 || !_onDevice(slot.single.kind)) continue;
        final event = slot.single;
        final candidates = outlook[_lookOf(event)];
        if (candidates == null) continue;
        final other = candidates
            .where(
              (other) =>
                  other.length == 1 &&
                  _sameOrganizer(event, other.single) &&
                  sameOutlook(event, other.single),
            )
            .firstOrNull;
        if (other == null) continue;
        other.add(event);
        paired.add(slot);
      }
      if (paired.isNotEmpty) {
        slots.removeWhere(paired.contains);
        folded = true;
      }
    }
  }
  if (!folded) return events;
  return [for (final slot in slots) _folded(slot, behind)];
}

/// The one-off events moved in this app, for the copies that haven't caught
/// up yet: each by its shared id, the start it had before its first move
/// and the one it has now.
///
/// Moving a one-off event breaks [oneOfEach]'s match, which goes by its
/// start, so for up to [hold] after a move a copy still at the old start is
/// folded into the moved one. After that it still is, and [behind] names it,
/// so the event can say that copy still shows the old time. A move is let go
/// once no copy is left at the old start ([settle]).
class CalendarMoves {
  CalendarMoves({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// How long a copy may take to catch up before it's named.
  static const Duration hold = Duration(minutes: 10);

  final DateTime Function() _now;

  /// The old match of each moved event, to its new one.
  final Map<String, String> _to = {};

  /// When each old match was last moved.
  final Map<String, DateTime> _at = {};

  bool get isEmpty => _to.isEmpty;

  /// Notes that [before] now starts at [start], all day as [allDay]. An
  /// event that repeats keeps its match, which goes by its occurrence, and
  /// one with no shared id has none, so neither needs noting. Moving it
  /// again moves on from where it went first, and moving it back lets go.
  void moved(CalendarEvent before, DateTime start, {bool? allDay}) {
    if (before.occurrence != null) return;
    final from = _matchOf(before);
    if (from == null) return;
    final to = _match(before.sharedId!, start, allDay ?? before.allDay)!;
    final first = [
      for (final MapEntry(:key, :value) in _to.entries)
        if (value == from) key,
    ];
    final origins = first.isEmpty ? [from] : first;
    for (final origin in origins) {
      if (origin == to) {
        _to.remove(origin);
        _at.remove(origin);
      } else {
        _to[origin] = to;
        _at[origin] = _now();
      }
    }
  }

  /// The copies folded into [shown] that are still at the old start after
  /// [hold]: the calendars to name as showing the old time.
  List<CalendarEvent> behind(CalendarEvent shown) {
    final now = _now();
    return [
      for (final copy in shown.copies)
        if (_matchOf(copy) case final match?)
          if (_to[match] != null && now.difference(_at[match]!) >= hold) copy,
    ];
  }

  /// Lets go of each move with no copy left at its old start among [read],
  /// everything read from every calendar.
  void settle(Iterable<CalendarEvent> read) {
    if (_to.isEmpty) return;
    final left = <String>{
      for (final event in read)
        if (_matchOf(event) case final match? when _to.containsKey(match))
          match,
    };
    _to.removeWhere((key, _) => !left.contains(key));
    _at.removeWhere((key, _) => !left.contains(key));
  }
}

/// The copy of [shown] a change goes to: of the copies that can be changed,
/// the organizer's first, then in the order copies stand for each other.
/// Null when none can be. The others follow through their own calendars.
CalendarEvent? copyToChange(CalendarEvent shown) {
  final open = [
    for (final copy in [shown, ...shown.copies])
      if (copy.canChange) copy,
  ];
  if (open.isEmpty) return null;
  open.sort((a, b) {
    final first = (b.organizing ? 1 : 0) - (a.organizing ? 1 : 0);
    return first != 0 ? first : _firstChoice(a, b);
  });
  return open.first;
}

bool _onDevice(CalendarKind kind) =>
    kind == CalendarKind.apple || kind == CalendarKind.android;

/// What two copies of one Outlook event without a shared id have alike.
String _lookOf(CalendarEvent event) => [
  event.title.trim().replaceAll(RegExp(r'\s+'), ' '),
  event.start.millisecondsSinceEpoch,
  event.end.millisecondsSinceEpoch,
  event.allDay,
].join('\u0000');

/// Whether no organizer is named differently on [a] and [b].
bool _sameOrganizer(CalendarEvent a, CalendarEvent b) {
  final one = a.organizer?.email?.trim().toLowerCase();
  final other = b.organizer?.email?.trim().toLowerCase();
  return one == null || other == null || one.isEmpty || other.isEmpty
      ? true
      : one == other;
}

/// The copy standing for [copies], each one left at an old start in
/// [behind] after those that moved.
CalendarEvent _folded(List<CalendarEvent> copies, Set<CalendarEvent> behind) {
  if (copies.length == 1) return copies.single;
  final sorted = [...copies]
    ..sort((a, b) {
      final late = (behind.contains(a) ? 1 : 0) - (behind.contains(b) ? 1 : 0);
      return late != 0 ? late : _firstChoice(a, b);
    });
  return sorted.first.withCopies(sorted.sublist(1));
}

/// Accounts connected here first, then a steady order, so the same copy
/// stands for the rest on every read.
int _firstChoice(CalendarEvent a, CalendarEvent b) {
  final byKind = _rank(a.kind).compareTo(_rank(b.kind));
  if (byKind != 0) return byKind;
  final byCalendar = a.calendarKey.compareTo(b.calendarKey);
  return byCalendar != 0 ? byCalendar : a.key.compareTo(b.key);
}

int _rank(CalendarKind kind) => switch (kind) {
  CalendarKind.google => 0,
  CalendarKind.outlook => 1,
  CalendarKind.apple => 2,
  CalendarKind.android => 3,
};

/// What two copies of one occurrence share, or null for an event with no
/// shared id.
String? _matchOf(CalendarEvent event) =>
    _match(event.sharedId, event.occurrence ?? event.start, event.allDay);

/// The match of the event with shared id [id] at [at].
String? _match(String? id, DateTime at, bool allDay) {
  if (id == null) return null;
  final shared = sharedEventId(id);
  if (shared.isEmpty) return null;
  final when = allDay
      ? _wholeDay(at).millisecondsSinceEpoch
      : at.millisecondsSinceEpoch;
  return '$shared\u0000${allDay ? 'd' : 't'}$when';
}

/// An all-day occurrence's date: midnight UTC as the calendar wrote it, or
/// the local day an instant falls on.
DateTime _wholeDay(DateTime at) {
  final utc = at.isUtc;
  if (utc &&
      at.hour == 0 &&
      at.minute == 0 &&
      at.second == 0 &&
      at.millisecond == 0) {
    return at;
  }
  return calendarDate(at);
}

/// The start of an Exchange meeting's global object id, as Outlook writes it
/// in hex: what Exchange gives a meeting for its iCalendar UID.
const String _exchangeId = '040000008200E00074C5B7101A82E008';

/// "vCal-Uid" and its version, before the UID of a meeting that came to
/// Exchange from another calendar.
const String _otherCalendarId = '7643616C2D55696401000000';

/// [id] as the copies compare it, without case.
///
/// Exchange names each occurrence of a repeating meeting by the series' id
/// with the occurrence's date written into bytes 16 to 19; with those
/// cleared it is the series' id, as other calendars hold it. A meeting that
/// came to Exchange from another calendar carries that calendar's UID inside
/// it, which is the one the others know.
String sharedEventId(String id) {
  final text = id.trim().toUpperCase();
  if (text.length < 40 ||
      !text.startsWith(_exchangeId) ||
      !RegExp(r'^[0-9A-F]+$').hasMatch(text) ||
      text.length.isOdd) {
    return id.trim().toLowerCase();
  }
  final other = text.indexOf(_otherCalendarId, 80);
  if (other >= 0 && other.isEven) {
    final uid = _ascii(text.substring(other + _otherCalendarId.length));
    if (uid != null) return uid.trim().toLowerCase();
  }
  return '${text.substring(0, 32)}00000000${text.substring(40)}'.toLowerCase();
}

/// The text [hex] spells up to its first zero byte, when every byte of it is
/// printable.
String? _ascii(String hex) {
  final bytes = <int>[];
  for (var at = 0; at + 1 < hex.length; at += 2) {
    final byte = int.parse(hex.substring(at, at + 2), radix: 16);
    if (byte == 0) break;
    if (byte < 0x20 || byte > 0x7E) return null;
    bytes.add(byte);
  }
  return bytes.isEmpty ? null : ascii.decode(bytes);
}
