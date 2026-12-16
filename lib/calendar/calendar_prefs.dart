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

  /// "Remind me to take notes when a meeting starts": off until the person
  /// turns it on. Only while it is on are the calendars read for it, the
  /// next day's meetings at a time (see MeetingReminders).
  bool get meetingStartReminders => _flag('meetingStart', false);
  set meetingStartReminders(bool value) => _setFlag('meetingStart', value);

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
