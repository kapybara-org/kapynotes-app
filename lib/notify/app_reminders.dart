import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import '../data/note.dart';
import '../data/note_days.dart';
import '../data/notes_store.dart';
import '../data/task_library.dart';
import 'day_check_in.dart';
import 'meeting_reminders.dart';
import 'plugin_reminder_host.dart';
import 'reminder.dart';
import 'reminder_host.dart';
import 'reminder_scheduler.dart';
import 'reminder_source.dart';

/// The file the scheduler keeps its own few things in: what it handed the
/// system, what it showed itself, and whether it has asked for permission.
const String remindersFileName = 'reminders.json';

/// The app's scheduler: the plugin, fed the notes, their days, the tasks and,
/// while their switches are on, the meetings starting in the next day and
/// the day's question, and run again whenever any of them changes.
ReminderScheduler appReminders({
  required NotesStore notes,
  required NoteDayStore days,
  TaskLibrary? tasks,
  MeetingReminders? meetings,
  DayCheckIn? checkIn,
  @visibleForTesting ReminderHost? host,
  @visibleForTesting LocalStore? store,
}) {
  final system = host ?? PluginReminderHost();
  return ReminderScheduler(
    host: system,
    store: store ?? LocalStore(fileName: remindersFileName),
    ready: () async {
      await notes.load();
      await days.load();
      // Every task time too, so none of them looks new on the next pass and
      // asks for permission at launch.
      await tasks?.load();
      // The first read follows on its own, so slow calendars never hold up
      // the notes' and tasks' reminders.
      if (meetings != null) {
        unawaited(meetings.start(heldBySystem: system.holdsSchedule));
      }
    },
    changes: Listenable.merge([
      notes,
      days,
      ?tasks,
      ?meetings,
      ?checkIn?.prefs,
    ]),
    stale: checkIn == null ? null : () => checkIn.stale,
    read: () {
      final byId = <String, Note>{
        for (final note in notes.allNotes) note.id: note,
      };
      final library = tasks != null && tasks.isLoaded ? tasks : null;
      return [
        ...readReminders(
          noteTimes: days.times,
          tasks: library?.index.entries ?? const [],
          noteOf: (id) => byId[id],
          docOf: (id) => library?.docs.get(id)?.doc,
        ),
        ...?meetings?.reminders,
        ...?checkIn?.reminders,
      ];
    },
  );
}

/// How long a start waits for the system to say which reminder, if any,
/// started the app, once the notes are read. Longer, and it starts as it
/// always does.
const Duration launchTapWait = Duration(milliseconds: 300);

/// The reminder tap that started the app, read beside the notes so the
/// first page is the tap's note: null when none did. A question's tap has
/// the notes' [days] read too, so its day's entry can be found.
Future<ReminderTap?> launchTap(
  ReminderScheduler reminders,
  NoteDayStore? days,
) async {
  final tap = await reminders.readLaunch();
  if (tap?.kind == ReminderKind.checkIn) await days?.load();
  return tap;
}

/// [tap], or null when it isn't there within [launchTapWait] from now.
Future<ReminderTap?> launchTapSoon(Future<ReminderTap?> tap) =>
    tap.timeout(launchTapWait, onTimeout: () => null);

/// Hands the system the last plan again in the zone the device is in now,
/// with the app closed: what Android's time-zone receiver runs. It reads only
/// the scheduler's own file and writes nothing of the notes.
Future<void> rescheduleSavedReminders() async {
  final store = LocalStore(fileName: remindersFileName);
  await store.load();
  final plan = ReminderScheduler.savedPlan(store);
  final scheduler = ReminderScheduler(
    host: PluginReminderHost(),
    store: store,
    read: () => plan,
  );
  try {
    await scheduler.host.initialize(onTap: (_, _) {}, onClockChanged: () {});
    await scheduler.refresh();
    await store.flush();
  } finally {
    scheduler.dispose();
    try {
      await PluginReminderHost.channel.invokeMethod<void>('done');
    } catch (_) {
      // Nobody waiting: not run by the receiver.
    }
  }
}
