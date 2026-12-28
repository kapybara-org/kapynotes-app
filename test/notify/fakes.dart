import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_host.dart';

class MemoryStore extends LocalStore {
  MemoryStore() : super(fileName: 'reminders-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

typedef Scheduled = ({
  DateTime at,
  String title,
  String body,
  String payload,
  bool exact,
  ReminderKind kind,
  List<ReminderAction> actions,
  DateTime? expires,
});

/// The system, as the scheduler sees it, kept in memory.
class FakeHost implements ReminderHost {
  FakeHost({this.holdsSchedule = true});

  @override
  final bool holdsSchedule;

  final Map<int, Scheduled> pending = {};
  final List<
    ({
      int id,
      String title,
      String body,
      String payload,
      ReminderKind kind,
      List<ReminderAction> actions,
    })
  >
  shown = [];
  final List<int> scheduled = [];
  final List<int> cancelled = [];
  int asked = 0;
  bool onTime = true;
  int allowedOnTime = 0;
  bool permitted = true;
  String? launch;
  String? launchedBy;

  /// While set and not complete, the system hasn't said what started the
  /// app.
  Completer<void>? launchHeld;

  /// While set and not complete, the system's side isn't ready.
  Completer<void>? initializeHeld;
  Set<int> refuse = {};
  ReminderResponse? onTap;
  VoidCallback? onClockChanged;

  @override
  Future<void> initialize({
    required ReminderResponse onTap,
    required VoidCallback onClockChanged,
  }) async {
    this.onTap = onTap;
    this.onClockChanged = onClockChanged;
    await initializeHeld?.future;
  }

  @override
  Future<String?> launchPayload() async {
    await launchHeld?.future;
    return launch;
  }

  @override
  Future<String?> launchAction() async => launchedBy;

  @override
  Future<List<HeldReminder>> held() async => [
    for (final MapEntry(key: id, value: s) in pending.entries)
      HeldReminder(id: id, title: s.title, body: s.body, payload: s.payload),
  ];

  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required String payload,
    required bool exact,
    ReminderKind kind = ReminderKind.note,
    List<ReminderAction> actions = const [],
    DateTime? expires,
  }) async {
    if (refuse.contains(id)) throw StateError('refused');
    scheduled.add(id);
    pending[id] = (
      at: at,
      title: title,
      body: body,
      payload: payload,
      exact: exact,
      kind: kind,
      actions: actions,
      expires: expires,
    );
  }

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    pending.remove(id);
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required String payload,
    ReminderKind kind = ReminderKind.note,
    List<ReminderAction> actions = const [],
    DateTime? expires,
  }) async {
    if (refuse.contains(id)) throw StateError('refused');
    shown.add((
      id: id,
      title: title,
      body: body,
      payload: payload,
      kind: kind,
      actions: actions,
    ));
  }

  @override
  Future<bool> canBeOnTime() async => onTime;

  @override
  Future<void> allowOnTime() async => allowedOnTime++;

  @override
  Future<void> askPermission() async => asked++;

  @override
  Future<bool> allowed() async => permitted;
}
