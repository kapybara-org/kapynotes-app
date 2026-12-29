import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import 'call_sense.dart';

/// What happens when a call starts, for every meeting or for one.
enum MeetingStart {
  /// A short question, before anything records. The default.
  ask,

  /// Recording starts by itself, saying so for 8 seconds with Don't record.
  record,

  /// Nothing happens; a meeting's note can still record when asked.
  never,
}

/// Where Kapy shows while a call is on.
enum MeetingPlace {
  /// At the top edge of the screen, around the notch where there is one.
  /// The default.
  topEdge,

  /// A card in the top right corner.
  corner,
}

/// How long a meeting's sound is kept, in the order Settings offers them.
/// Null keeps it until the note is deleted. The notes and the words always
/// stay.
const List<Duration?> meetingSoundKeeps = [
  Duration(days: 7),
  Duration(days: 30),
  Duration(days: 90),
  null,
];

/// The chat line offered at the start of a recording, until the person
/// writes their own.
const String meetingChatLineByDefault =
    'I’m recording this call to take notes. Say if you’d rather I didn’t.';

/// The longest chat line kept.
const int meetingChatLineMax = 280;

/// An app that has used the microphone: a call app, most likely.
@immutable
class MeetingApp {
  const MeetingApp({
    required this.id,
    required this.name,
    required this.lastUsed,
    required this.on,
  });

  /// The app's bundle id or, elsewhere, its program's name.
  final String id;

  /// The app's own name, as the system lists it under Privacy.
  final String name;
  final DateTime lastUsed;

  /// Whether a call in it counts.
  final bool on;
}

/// The person's choices about meetings: when a call starts, where Kapy
/// shows, which calls count, what happens while recording and after.
///
/// Kept in this device's own preferences and never synced: another
/// computer has other apps, and may not record at all. A meeting's own
/// choice is filed under a digest of which meeting it is, since a
/// calendar's id is often an email address and nothing here should name
/// one.
class MeetingPrefs extends ChangeNotifier {
  MeetingPrefs(this._store);

  final LocalStore _store;

  static const String storeKey = 'meetings.v1';

  /// The most apps kept: the ones used longest ago go first.
  static const int appsMax = 40;

  /// The most meetings with a choice of their own kept: the oldest choices
  /// go first.
  static const int meetingsMax = 500;

  static Map<String, Object?> _map(Object? value) => value is Map
      ? {for (final MapEntry(:key, :value) in value.entries) '$key': value}
      : {};

  Map<String, Object?> get _data => _map(_store.data[storeKey]);

  void _put(Map<String, Object?> data) {
    _store.putNow(storeKey, data);
    notifyListeners();
  }

  bool _flag(String key, bool byDefault) {
    final value = _data[key];
    return value is bool ? value : byDefault;
  }

  void _setFlag(String key, bool value, {required bool byDefault}) {
    if (_flag(key, byDefault) == value) return;
    _put({..._data, key: value});
  }

  static T _named<T extends Enum>(List<T> values, Object? name, T byDefault) =>
      values.where((value) => value.name == name).firstOrNull ?? byDefault;

  /// What happens when a call starts, unless a meeting has its own choice.
  MeetingStart get start =>
      _named(MeetingStart.values, _data['start'], MeetingStart.ask);
  set start(MeetingStart value) {
    if (start == value) return;
    _put({..._data, 'start': value.name});
  }

  MeetingPlace get place =>
      _named(MeetingPlace.values, _data['place'], MeetingPlace.topEdge);
  set place(MeetingPlace value) {
    if (place == value) return;
    _put({..._data, 'place': value.name});
  }

  /// Only calls while a meeting on the person's calendar is on count. Off:
  /// any call in an app that's on.
  bool get calendarOnly => _flag('calendarOnly', false);
  set calendarOnly(bool value) =>
      _setFlag('calendarOnly', value, byDefault: false);

  bool get stopWhenCallEnds => _flag('stopWithCall', true);
  set stopWhenCallEnds(bool value) =>
      _setFlag('stopWithCall', value, byDefault: true);

  /// A line to copy into the call's chat is offered when recording starts.
  /// It is never posted. Off until the person turns it on in Settings.
  bool get offerChatLine => _flag('offerChatLine', false);
  set offerChatLine(bool value) =>
      _setFlag('offerChatLine', value, byDefault: false);

  /// The line offered: the person's own, or [meetingChatLineByDefault].
  String get chatLine => switch (_data['chatLine']) {
    final String line when line.trim().isNotEmpty => line,
    _ => meetingChatLineByDefault,
  };

  /// Blank, or the default itself, goes back to the default.
  set chatLine(String value) {
    var line = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (line.length > meetingChatLineMax) {
      line = line.substring(0, meetingChatLineMax).trimRight();
    }
    if (line == chatLine) return;
    final data = {..._data};
    if (line.isEmpty || line == meetingChatLineByDefault) {
      data.remove('chatLine');
    } else {
      data['chatLine'] = line;
    }
    _put(data);
  }

  /// False on a Linux computer without pactl, where no call is noticed.
  /// Found out at each start, never kept.
  bool get noticesCalls => _noticesCalls;
  bool _noticesCalls = true;
  set noticesCalls(bool value) {
    if (_noticesCalls == value) return;
    _noticesCalls = value;
    notifyListeners();
  }

  /// True where the control is a desktop notification, not a window of its
  /// own: GNOME on Wayland. Found out at each start, never kept.
  bool get controlIsNotification => _controlIsNotification;
  bool _controlIsNotification = false;
  set controlIsNotification(bool value) {
    if (_controlIsNotification == value) return;
    _controlIsNotification = value;
    notifyListeners();
  }

  /// Whether the person was asked, once, before Record by itself with any
  /// call counting recorded every call without a question.
  bool get everyCallAsked => _flag('everyCallAsked', false);
  set everyCallAsked(bool value) =>
      _setFlag('everyCallAsked', value, byDefault: false);

  /// How long the sound is kept: one of [meetingSoundKeeps].
  Duration? get keepSound => switch (_data['keepDays']) {
    0 => null,
    final int days when meetingSoundKeeps.contains(Duration(days: days)) =>
      Duration(days: days),
    _ => const Duration(days: 30),
  };

  set keepSound(Duration? value) {
    if (!meetingSoundKeeps.contains(value) || keepSound == value) return;
    _put({..._data, 'keepDays': value?.inDays ?? 0});
  }

  // ---------------------------------------------------------------------------
  // The apps

  Map<String, Object?> get _apps => _map(_data['apps']);

  /// The apps calls were in, the latest first: none of the system's
  /// listeners, nor one without a name a person would know, which an
  /// earlier version kept.
  List<MeetingApp> get apps {
    final apps = [
      for (final MapEntry(:key, :value) in _apps.entries)
        if (!isSystemListener(key))
          if (_appOf(key, _map(value)) case final app?
              when personName(app.name, key) != null)
            app,
    ];
    apps.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
    return apps;
  }

  static MeetingApp? _appOf(String id, Map<String, Object?> data) {
    final name = data['name'];
    final used = data['used'];
    if (name is! String || used is! int) return null;
    return MeetingApp(
      id: id,
      name: name,
      lastUsed: DateTime.fromMillisecondsSinceEpoch(used),
      on: data['on'] != false,
    );
  }

  /// [id] by itself, or null when it hasn't used the microphone yet.
  MeetingApp? app(String id) => _appOf(id, _map(_apps[id]));

  /// [id], named [name], was in a call at [at]. A new app is on. One the
  /// system gives no name a person would know isn't kept: it would show
  /// as an id such as com.apple.CoreSpeech.
  void sawApp(String id, String name, DateTime at) {
    if (id.isEmpty || isSystemListener(id)) return;
    final apps = _apps;
    final before = _map(apps[id]);
    final label =
        personName(name, id) ?? personName('${before['name'] ?? ''}', id);
    if (label == null) return;
    apps[id] = {...before, 'name': label, 'used': at.millisecondsSinceEpoch};
    if (apps.length > appsMax) {
      // One turned off stays off: it is never the one let go.
      final oldest = [
        for (final entry in apps.entries)
          if (_map(entry.value)['on'] != false) entry,
      ]..sort((a, b) => _used(a.value).compareTo(_used(b.value)));
      for (final entry in oldest.take(apps.length - appsMax)) {
        apps.remove(entry.key);
      }
    }
    _put({..._data, 'apps': apps});
  }

  static int _used(Object? data) => switch (_map(data)['used']) {
    final int used => used,
    _ => 0,
  };

  void setAppOn(String id, bool on) {
    final apps = _apps;
    final before = _map(apps[id]);
    if (before.isEmpty || (before['on'] != false) == on) return;
    apps[id] = {...before, 'on': on};
    _put({..._data, 'apps': apps});
  }

  // ---------------------------------------------------------------------------
  // A meeting's own choice

  static String _digest(String text) =>
      sha256.convert(utf8.encode(text)).toString().substring(0, 16);

  Map<String, Object?> get _meetings => _map(_data['meetings']);

  /// The choice made for the meeting [keys] name, any one of them, or null
  /// when it follows [start]. A repeating meeting's keys name the series, so
  /// every occurrence keeps it.
  MeetingStart? meetingStart(Iterable<String> keys) {
    final meetings = _meetings;
    for (final key in keys) {
      final choice = _map(meetings[_digest(key)])['start'];
      final start = MeetingStart.values
          .where((value) => value.name == choice)
          .firstOrNull;
      if (start != null) return start;
    }
    return null;
  }

  /// Sets the meeting [keys] name to [value], or back to following [start]
  /// with null. [at] orders the choices, so the oldest go past
  /// [meetingsMax].
  void setMeetingStart(
    Iterable<String> keys,
    MeetingStart? value, {
    DateTime? at,
  }) {
    final digests = {for (final key in keys) _digest(key)};
    if (digests.isEmpty) return;
    final meetings = _meetings;
    final when = (at ?? DateTime.now()).millisecondsSinceEpoch;
    var changed = false;
    for (final digest in digests) {
      final before = _map(meetings[digest])['start'];
      if (value == null) {
        changed |= meetings.remove(digest) != null;
      } else if (before != value.name) {
        meetings[digest] = {'start': value.name, 'at': when};
        changed = true;
      }
    }
    if (!changed) return;
    if (meetings.length > meetingsMax) {
      int at(Object? data) => switch (_map(data)['at']) {
        final int at => at,
        _ => 0,
      };
      final oldest = meetings.entries.toList()
        ..sort((a, b) => at(a.value).compareTo(at(b.value)));
      for (final entry in oldest.take(meetings.length - meetingsMax)) {
        meetings.remove(entry.key);
      }
    }
    _put({..._data, 'meetings': meetings});
  }
}
