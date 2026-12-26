import '../apple_channel.dart';
import '../import_model.dart';
import '../repeats.dart';
import '../task_lists.dart';

/// Reads Reminders on this device through EventKit, read-only. Each list
/// becomes a folder and a note of its reminders, each with its date, alert
/// and repeat. EventKit doesn't give Reminders' tags,
/// subtasks, sections, flags or pictures, so those stay behind, and
/// priorities are dropped as for every task app.
class RemindersSource extends ImportDirectSource {
  const RemindersSource({this.channel = const AppleImportChannel(), this.now});

  final AppleImportChannel channel;
  final DateTime Function()? now;

  @override
  ImportApp get app => ImportApp.reminders;

  @override
  Future<ImportRead> readHere({
    void Function(int done, int total)? progress,
  }) async {
    final data = await channel.reminders();
    final moment = (now ?? DateTime.now)();
    final byList = {
      for (final list in appleMaps(data['lists']))
        ?appleText(list['id']): (
          title: appleText(list['title'])?.trim() ?? 'Reminders',
          items: <Map<String, Object?>>[],
        ),
    };
    final reminders = appleMaps(data['reminders']);
    for (final reminder in reminders) {
      byList[reminder['list']]?.items.add(reminder);
    }
    progress?.call(reminders.length, reminders.length);

    final notes = <ImportedNote>[];
    final skipped = <ImportSkip>[];
    for (final MapEntry(key: id, value: list) in byList.entries) {
      final items = list.items
          .where((r) => appleText(r['title']) != null)
          .toList();
      if (items.isEmpty) {
        skipped.add(ImportSkip(ImportSkipReason.empty, name: list.title));
        continue;
      }
      DateTime? first;
      DateTime? last;
      for (final item in items) {
        for (final at in [
          appleDate(item['created']),
          appleDate(item['modified']),
          appleDate(item['completionDate']),
        ]) {
          if (at == null) continue;
          if (first == null || at.isBefore(first)) first = at;
          if (last == null || at.isAfter(last)) last = at;
        }
      }
      notes.add(
        taskListNote(
          key: 'reminders:$id',
          list: list.title,
          folder: [list.title],
          tasks: [for (final item in items) _task(item)],
          createdAt: first ?? moment,
          updatedAt: last ?? first ?? moment,
          now: moment,
        ),
      );
    }
    return ImportRead(app: app, notes: notes, skipped: skipped);
  }
}

ImportedTask _task(Map<String, Object?> item) {
  final due = appleMap(item['due']);
  final at = appleDate(due['at'])?.toLocal();
  final day = at ?? DateTime.tryParse('${due['date']}');
  final recurrence = appleMap(item['recurrence']);
  return ImportedTask(
    text: appleText(item['title'])!.trim(),
    done: item['completed'] == true,
    due: day == null ? null : DateTime(day.year, day.month, day.day),
    dueMinute: at == null ? null : at.hour * 60 + at.minute,
    rule: day == null || recurrence.isEmpty
        ? null
        : repeatOfEventKit(recurrence, day),
    repeat: reminderRepeat(recurrence),
    remind: item['alarm'] is bool ? item['alarm']! as bool : null,
    details: [?appleText(item['notes']), ?appleText(item['url'])],
  );
}

const _weekdays = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];

/// How a reminder repeats, in words: "every week", "every 2 days", "every
/// Saturday", "every Mon and Thu". [rule] is EventKit's: frequency, interval
/// and weekdays, numbered 1 for Sunday to 7 for Saturday.
String? reminderRepeat(Map<String, Object?> rule) {
  final unit = switch (rule['frequency']) {
    'daily' => 'day',
    'weekly' => 'week',
    'monthly' => 'month',
    'yearly' => 'year',
    _ => null,
  };
  if (unit == null) return null;
  final interval = rule['interval'] is int ? rule['interval']! as int : 1;
  final every = interval > 1 ? 'every $interval ${unit}s' : 'every $unit';
  final days = [
    for (final day in (rule['weekdays'] as List?) ?? const [])
      if (day is int && day >= 1 && day <= 7) _weekdays[day - 1],
  ];
  if (unit != 'week' || days.isEmpty) return every;
  final names = days.length == 1
      ? days.single
      : '${days.take(days.length - 1).map((d) => d.substring(0, 3)).join(', ')} '
            'and ${days.last.substring(0, 3)}';
  return interval > 1 ? '$every on $names' : 'every $names';
}
