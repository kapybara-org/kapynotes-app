import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import '../data/note.dart';
import '../data/note_days.dart';
import '../data/notes_store.dart';
import '../data/task_library.dart';
import 'plugin_reminder_host.dart';
import 'reminder_scheduler.dart';
import 'reminder_source.dart';

/// The file the scheduler keeps its own few things in: what it handed the
/// system, what it showed itself, and whether it has asked for permission.
const String remindersFileName = 'reminders.json';

/// The app's scheduler: the plugin, fed the notes, their days and the tasks,
/// and run again whenever any of them changes.
ReminderScheduler appReminders({
  required NotesStore notes,
  required NoteDayStore days,
  TaskLibrary? tasks,
}) => ReminderScheduler(
  host: PluginReminderHost(),
  store: LocalStore(fileName: remindersFileName),
  ready: () async {
    await notes.load();
    await days.load();
    // Every task time too, so none of them looks new on the next pass and
    // asks for permission at launch.
    await tasks?.load();
  },
  changes: Listenable.merge([notes, days, ?tasks]),
  read: () {
    final byId = <String, Note>{
      for (final note in notes.allNotes) note.id: note,
    };
    final library = tasks != null && tasks.isLoaded ? tasks : null;
    return readReminders(
      noteReminders: days.reminders,
      tasks: library?.index.entries ?? const [],
      noteOf: (id) => byId[id],
      docOf: (id) => library?.docs.get(id)?.doc,
    );
  },
);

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
    await scheduler.host.initialize(onTap: (_) {}, onClockChanged: () {});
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
