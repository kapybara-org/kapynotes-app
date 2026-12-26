import 'dart:convert';
import 'dart:ui' show Color;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import 'calendar_model.dart';

/// The colours a calendar can be given here, in the order Settings offers
/// them.
const List<Color> calendarColors = [
  Color(0xFF6D88BE),
  Color(0xFFC9A447),
  Color(0xFFC4734F),
  Color(0xFF8F9B55),
  Color(0xFF4F9A9B),
  Color(0xFF5FA071),
  Color(0xFF9C77B4),
  Color(0xFFC46F84),
];

/// How early a meeting can remind, in the order Settings offers them.
const List<Duration> meetingLeads = [
  Duration.zero,
  Duration(minutes: 5),
  Duration(minutes: 10),
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(hours: 1),
];

/// What stands beside Kapy's icon in the menu bar or tray while a meeting
/// starts in the next 24 hours, in the order Settings offers them. The
/// panel and the icon's menu list the meetings unless it is [off].
enum MenuBarMeetings {
  nameAndTime('Name and time'),
  timeOnly('Only the time'),
  off('Off');

  const MenuBarMeetings(this.label);

  final String label;
}

/// What this device shows of its calendars: which calendars, in which
/// colours, and the Show and Meeting notes switches.
///
/// Kept in the device's own preferences and never synced: another computer
/// may not have the same calendars. Calendars and accounts are filed under
/// a digest of their ids, since a Google calendar's id is often an email
/// address, and nothing here should name one.
class CalendarPrefs extends ChangeNotifier {
  CalendarPrefs(this._store);

  final LocalStore _store;

  static const String storeKey = 'calendars.v1';

  /// [value] as a map with text keys: JSON from disk and maps made here
  /// are typed differently.
  static Map<String, Object?> _map(Object? value) => value is Map
      ? {for (final MapEntry(:key, :value) in value.entries) '$key': value}
      : {};

  Map<String, Object?> get _data => _map(_store.data[storeKey]);

  bool _flag(String key, bool byDefault) {
    final value = _data[key];
    return value is bool ? value : byDefault;
  }

  void _put(Map<String, Object?> data) {
    _store.putNow(storeKey, data);
    notifyListeners();
  }

  void _setFlag(String key, bool value) {
    if (_flag(key, !value) == value) return;
    _put({..._data, key: value});
  }

  /// Whether Apple Calendar's events are shown. Off until the person turns
  /// it on, which is also when macOS asks.
  bool get deviceCalendarsOn => _flag('device', false);
  set deviceCalendarsOn(bool value) => _setFlag('device', value);

  bool get allDayEvents => _flag('allDay', true);
  set allDayEvents(bool value) => _setFlag('allDay', value);

  bool get declinedMeetings => _flag('declined', false);
  set declinedMeetings(bool value) => _setFlag('declined', value);

  /// A note made from a meeting starts with its time and the people in it,
  /// under its title. Off until turned on: the meeting line already says them.
  bool get meetingDetails => _flag('meetingDetails', false);
  set meetingDetails(bool value) => _setFlag('meetingDetails', value);

  /// A note made from a meeting links the notes of earlier meetings with the
  /// same people.
  bool get linkEarlierNotes => _flag('linkEarlier', true);
  set linkEarlierNotes(bool value) => _setFlag('linkEarlier', value);

  /// "Remind me to take notes": off until the person turns it on. Only while
  /// it is on are the calendars read for it, the next day's meetings at a
  /// time (see MeetingReminders). Turning it off forgets [meetingsRead].
  bool get meetingReminders => _flag('meetingStart', false);
  set meetingReminders(bool value) {
    if (meetingReminders == value) return;
    _put({..._data, 'meetingStart': value}..remove('meetingsRead'));
  }

  /// How long before a meeting starts its reminder comes: one of
  /// [meetingLeads], at the start until the person picks another.
  Duration get meetingLead {
    final minutes = _data['meetingLead'];
    final lead = Duration(minutes: minutes is int ? minutes : 0);
    return meetingLeads.contains(lead) ? lead : Duration.zero;
  }

  set meetingLead(Duration value) {
    if (!meetingLeads.contains(value) || meetingLead == value) return;
    _put({..._data, 'meetingLead': value.inMinutes});
  }

  /// When the calendars were last read for meeting reminders while the
  /// switch was on, how early they reminded then, and the system's ids of
  /// the meetings that read handed over: what an earlier run of the app had
  /// already handed over. Only the time, the lead and those numbers, nothing
  /// of the meetings.
  ({DateTime at, Duration lead, Set<int> reminded})? get meetingsRead {
    final read = _map(_data['meetingsRead']);
    final at = read['at'];
    final lead = read['lead'];
    final reminded = read['reminded'];
    if (at is! int || lead is! int) return null;
    return (
      at: DateTime.fromMillisecondsSinceEpoch(at),
      lead: Duration(minutes: lead),
      reminded: {
        if (reminded is List)
          for (final id in reminded)
            if (id is int) id,
      },
    );
  }

  /// Keeps [meetingsRead] without telling anyone: nothing shown changes.
  void markMeetingsRead(
    ({DateTime at, Duration lead, Set<int> reminded}) read,
  ) {
    if (!meetingReminders) return;
    _store.put(storeKey, {
      ..._data,
      'meetingsRead': {
        'at': read.at.millisecondsSinceEpoch,
        'lead': read.lead.inMinutes,
        'reminded': [...read.reminded],
      },
    });
  }

  /// What the menu bar or tray shows of the meetings in the next 24 hours:
  /// the name and the time until it starts, until the person picks another.
  /// Only while it isn't [MenuBarMeetings.off] are the calendars read for
  /// it, with the calendar closed (see NextMeetings).
  MenuBarMeetings get menuBarMeetings => switch (_data['menuBar']) {
    final String name =>
      MenuBarMeetings.values.asNameMap()[name] ?? MenuBarMeetings.nameAndTime,
    _ => MenuBarMeetings.nameAndTime,
  };

  set menuBarMeetings(MenuBarMeetings value) {
    if (menuBarMeetings == value) return;
    _put({..._data, 'menuBar': value.name});
  }

  /// Whether the calendar panel has shown its first run, the one time it
  /// offers to connect a calendar.
  bool get panelIntroSeen => _flag('panelIntroSeen', false);
  set panelIntroSeen(bool value) => _setFlag('panelIntroSeen', value);

  static String _digest(String text) =>
      sha256.convert(utf8.encode(text)).toString().substring(0, 16);

  Map<String, Object?> get _accounts => _map(_data['accounts']);

  Map<String, Object?> _choice(CalendarInfo calendar) => _map(
    _map(_accounts[_digest(calendar.accountKey)])[_digest(calendar.key)],
  );

  void _setChoice(CalendarInfo calendar, String key, Object? value) {
    final accountKey = _digest(calendar.accountKey);
    final calendarKey = _digest(calendar.key);
    final choices = _map(_accounts[accountKey]);
    final choice = {..._choice(calendar), key: value}
      ..removeWhere((_, value) => value == null);
    _put({
      ..._data,
      'accounts': {
        ..._accounts,
        accountKey: {...choices, calendarKey: choice},
      },
    });
  }

  bool isShown(CalendarInfo calendar) {
    final shown = _choice(calendar)['shown'];
    return shown is bool ? shown : calendar.shownByDefault;
  }

  void setShown(CalendarInfo calendar, bool shown) {
    if (isShown(calendar) == shown) return;
    _setChoice(calendar, 'shown', shown);
  }

  /// The colour picked here, or else the calendar's own.
  Color? colorOf(CalendarInfo calendar) {
    final picked = _choice(calendar)['color'];
    if (picked is int && picked >= 0 && picked < calendarColors.length) {
      return calendarColors[picked];
    }
    return calendar.color;
  }

  void setColor(CalendarInfo calendar, Color color) {
    final index = calendarColors.indexOf(color);
    if (index < 0) return;
    _setChoice(calendar, 'color', index);
  }

  /// Says every choice here went at once, with the record that held them:
  /// the notes were removed from this device. Each reads as by default.
  void forgotten() {
    _store.data.remove(storeKey);
    notifyListeners();
  }

  /// Forgets what was picked for [accountKey]'s calendars: the account was
  /// removed. Not when it only needs reconnecting.
  void forgetAccount(String accountKey) {
    final digest = _digest(accountKey);
    if (!_accounts.containsKey(digest)) return;
    _put({
      ..._data,
      'accounts': {..._accounts}..remove(digest),
    });
  }
}
