import '../data/note.dart';
import '../mcp/mcp_library.dart';
import 'model_day.dart';

/// What a question asks about the person's own Kapy Notes beyond the words
/// of their notes.
enum KapyFactTopic {
  counts,
  day,
  tasks,
  folders,
  tags,
  titles,
  settings,
  shortcuts,
  account,
}

/// The title of the note Kapy AI reads [kapyFacts] in.
const String kapyFactsTitle = 'Your Kapy Notes';

/// The most a facts note holds, so a question about everything still
/// leaves the notes their room.
const int kapyFactsMaxChars = 8000;

RegExp _any(List<String> words) => RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(${words.join('|')})(?![\\p{L}\\p{M}\\p{N}])',
  caseSensitive: false,
  unicode: true,
);

const _monthWords = [
  'jan(uary)?',
  'feb(ruary)?',
  'mar(ch)?',
  'apr(il)?',
  'may',
  'june?',
  'july?',
  'aug(ust)?',
  'sep(t|tember)?',
  'oct(ober)?',
  'nov(ember)?',
  'dec(ember)?',
];
const _weekdayWords = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

final _topics = <KapyFactTopic, RegExp>{
  KapyFactTopic.counts: _any([
    'how many',
    'how much',
    'count',
    'number of',
    'total',
    'streak',
    'most',
    'least',
    'average',
    'stats',
    'statistics',
    'wrote',
    'written',
    'kitne',
    'kitna',
    'kitni',
    'कितने',
    'कितनी',
    'कितना',
    ..._monthWords,
    'this year',
    'last year',
    'this month',
    'last month',
  ]),
  KapyFactTopic.day: _any([
    'today',
    'yesterday',
    'tomorrow',
    'aaj',
    'kal',
    'आज',
    'कल',
    'this week',
    'last week',
    'on the',
    r'\d{4}-\d{2}-\d{2}',
    ..._weekdayWords,
    ..._monthWords,
  ]),
  KapyFactTopic.tasks: _any([
    'tasks?',
    'to-?dos?',
    'to do',
    'checklists?',
    'pending',
    'due',
    'unfinished',
    'open tasks',
    'kaam',
    'काम',
  ]),
  KapyFactTopic.folders: _any(['notebooks?', 'folders?', 'नोटबुक', 'फ़ोल्डर']),
  KapyFactTopic.tags: _any(['tags?', 'tagged', 'labels?', 'टैग']),
  KapyFactTopic.titles: _any([
    r'(all|every|each)( of)? (my|the) notes?',
    'every note',
    'each note',
    'which notes',
    r'list (all|every|my)',
    r'list of (all |my )?notes',
    'titles?',
    r'(sab|saare|saari)( mere)? notes?',
    'सब नोट्स',
    'सारे नोट्स',
    'pinned',
    'archived?',
    'archive',
  ]),
  KapyFactTopic.settings: _any([
    'settings?',
    'preferences?',
    'themes?',
    'dark',
    'light',
    'night',
    'fonts?',
    'paper',
    'page width',
    'width',
    'text size',
    'spell(ing)?',
    'format',
    'markdown',
    'date line',
    'number format',
    'summary',
    'summaries',
    'noise',
    'translation',
    'language',
    'time ?zone',
    'on top',
    'turned on',
    'turned off',
    'switched on',
    'enabled',
    'disabled',
    'mode',
    'appearance',
    'look',
    'results',
    'ask before',
  ]),
  KapyFactTopic.shortcuts: _any([
    'shortcuts?',
    'keyboard',
    'keys?',
    'hotkeys?',
    'cmd',
    'ctrl',
    'command',
  ]),
  KapyFactTopic.account: _any([
    r'(my|which|what|current|the) plan',
    r'(pro|free) plan',
    'kapy notes pro',
    'credits?',
    'subscription',
    'subscribed',
    'trial',
    'pay(ment|ing)?',
    'billing',
    'renews?',
    'devices?',
    'signed in',
    'sign in',
    'account',
    'email',
    'sync(ing)?',
    'storage',
  ]),
};

/// The topics [question] asks about.
Set<KapyFactTopic> kapyFactTopics(String question) => {
  for (final MapEntry(:key, :value) in _topics.entries)
    if (value.hasMatch(question)) key,
};

/// What the app knows about the person's own Kapy Notes that [topics] need,
/// worked out here and now: how many notes, their streak, a day's notes and
/// tasks, folders, tags, titles, settings, shortcuts and [account] lines.
/// Null when the question needs none of it.
///
/// With [lately], the question asks what the person has been doing, or found
/// nothing to read by its words: its days are the last week's.
///
/// Hidden Notes count only while [hiddenOpen]; otherwise nothing here says
/// they exist. Nothing secret is in it: settings list no key, PIN or
/// password.
String? kapyFacts({
  required Set<KapyFactTopic> topics,
  required String question,
  required McpLibrary library,
  required DateTime today,
  required int streak,
  bool hiddenOpen = false,
  List<String> account = const [],
  bool lately = false,
}) {
  if (topics.isEmpty) return null;
  final visible = library.list(place: McpPlace.notesAndArchive);
  final hidden = hiddenOpen
      ? [
          for (final note in library.notes.allNotes)
            if (note.isHidden && !note.isTrashed) note,
        ]
      : const <Note>[];
  final all = [...visible, ...hidden];
  final lines = <String>[
    'What the Kapy Notes app knows about the person\'s own notes and setup, '
        'worked out on their device just now. It is no note they wrote, so '
        'it is never named as one. Today is ${modelDay(today)}.',
  ];
  void section(String heading, Iterable<String> items) {
    final list = items.toList();
    if (list.isEmpty) return;
    lines
      ..add('')
      ..add(heading)
      ..addAll(list);
  }

  if (topics.contains(KapyFactTopic.counts)) {
    final notes = all.where((note) => !note.isDrawing).toList();
    final byMonth = <String, int>{};
    for (final note in notes) {
      final made = note.createdAt.toLocal();
      final key = '${made.year}-${_two(made.month)}';
      byMonth[key] = (byMonth[key] ?? 0) + 1;
    }
    final months = [
      for (var back = 0; back < 13; back++)
        DateTime(today.year, today.month - back),
    ];
    section('Counts:', [
      '- Notes: ${notes.length} (${notes.where((n) => n.isArchived).length} '
          'in Archive), drawings: ${all.length - notes.length}',
      '- Pinned: ${all.where((n) => library.notes.pinnedNoteIds.contains(n.id)).length}, '
          'shared: ${all.where((n) => n.isShared).length}',
      if (hiddenOpen) '- In Hidden Notes, which is open now: ${hidden.length}',
      '- Writing streak: $streak ${streak == 1 ? 'day' : 'days'} in a row',
      '- Notes made each month, newest first: ${[for (final month in months) '${_monthName(month)}: ${byMonth['${month.year}-${_two(month.month)}'] ?? 0}'].join(', ')}',
      if (byMonth.isNotEmpty)
        '- First note made: ${_iso(all.map((n) => n.createdAt.toLocal()).reduce((a, b) => a.isBefore(b) ? a : b))}',
    ]);
  }
  if (topics.contains(KapyFactTopic.day)) {
    final days = _daysIn(question, today, lately: lately);
    for (final day in days) {
      final on = [
        for (final note in all)
          if (_sameDay(library.dayOf(note), day)) note,
      ];
      section('${_iso(day)} (${_weekday(day)}):', [
        if (on.isEmpty) '- No notes',
        for (final note in on.take(30)) '- ${_line(note, library)}',
        for (final note in on.take(30))
          for (final task in library.tasksIn(note).take(20))
            '  - task in “${_clip(note.title)}”: ${task.done ? '[done]' : '[open]'} ${_clip(task.text)}',
      ]);
    }
  }
  if (topics.contains(KapyFactTopic.tasks)) {
    final tasks = library.tasks();
    final open = tasks.where((task) => !task.done).toList();
    section(
      'Tasks: ${open.length} open, ${tasks.length - open.length} done. Open ones:',
      [
        for (final task in open.take(60))
          '- ${_clip(task.text)} (in “${_clip(task.note.title)}”, ${_iso(library.dayOf(task.note))}${_due(library, task)}${_repeats(library, task)})',
      ],
    );
  }
  if (topics.contains(KapyFactTopic.folders) && library.folders != null) {
    final byId = {for (final note in visible) note.id: note};
    final folders = library.listFolders();
    section('Notebooks (people may also say folders):', [
      if (folders.isEmpty) '- None',
      for (final folder in folders)
        '- ${folder['name']}${folder['parent_id'] == null ? '' : ' (inside ${folders.where((f) => f['id'] == folder['parent_id']).map((f) => f['name']).firstOrNull})'}: '
            '${[for (final id in (folder['notes']! as List).take(20))
              if (byId[id] case final note?) '“${_clip(note.title)}”'].join(', ')}',
    ]);
  }
  if (topics.contains(KapyFactTopic.tags) && library.tags != null) {
    final tags = library.allTags();
    section('Tags:', [
      if (tags.isEmpty) '- None',
      for (final (:tag, :notes) in tags)
        '- ${tag.name.v} (${tag.colour.v}): $notes ${notes == 1 ? 'note' : 'notes'}: '
            '${[for (final note in visible.where((n) => library.tagsOf(n).any((t) => t.id == tag.id)).take(20)) '“${_clip(note.title)}”'].join(', ')}',
    ]);
  }
  if (topics.contains(KapyFactTopic.titles)) {
    final newest = [...all]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    section('Notes, last changed first:', [
      for (final note in newest.take(80)) '- ${_line(note, library)}',
    ]);
  }
  final settings = library.settings?.all ?? const [];
  if (topics.contains(KapyFactTopic.settings)) {
    section('Settings:', [
      for (final setting in settings)
        if (!setting.id.startsWith('shortcut_'))
          '- ${setting.title} (${setting.place}): ${setting.read()}'
              '${setting.write == null ? ', changes only in Settings' : ''}',
    ]);
  }
  if (topics.contains(KapyFactTopic.shortcuts)) {
    section('Shortcuts:', [
      for (final setting in settings)
        if (setting.id.startsWith('shortcut_'))
          '- ${setting.title.replaceFirst(RegExp(r' shortcut$'), '')}: ${setting.read()}',
    ]);
  }
  if (topics.contains(KapyFactTopic.account)) {
    section('Account:', [for (final line in account) '- $line']);
  }
  if (lines.length == 1) return null;
  final text = lines.join('\n');
  return text.length <= kapyFactsMaxChars
      ? text
      : '${text.substring(0, kapyFactsMaxChars)}\n…';
}

/// A note as a line: its title, its day, and what else marks it.
String _line(Note note, McpLibrary library) {
  final marks = [
    if (note.isDrawing) 'drawing',
    if (library.notes.pinnedNoteIds.contains(note.id)) 'pinned',
    if (note.isArchived) 'in Archive',
    if (note.isHidden) 'in Hidden Notes',
    if (note.isShared) 'shared',
    for (final tag in library.tagsOf(note)) '#${tag.name.v}',
  ];
  return '“${_clip(note.title)}”, ${_iso(library.dayOf(note))}'
      '${marks.isEmpty ? '' : ', ${marks.join(', ')}'}';
}

/// The days [question] names: today, yesterday and tomorrow, a weekday (the
/// last one, or today), a date written out, or the last week's days, as
/// for a question about what the person has been doing [lately].
List<DateTime> _daysIn(String question, DateTime now, {bool lately = false}) {
  final today = DateTime(now.year, now.month, now.day);
  final lower = question.toLowerCase();
  final days = <DateTime>{};
  if (RegExp(r'\btoday\b|\baaj\b|आज').hasMatch(lower)) days.add(today);
  if (RegExp(r'\byesterday\b').hasMatch(lower)) {
    days.add(DateTime(today.year, today.month, today.day - 1));
  }
  if (RegExp(r'\btomorrow\b').hasMatch(lower)) {
    days.add(DateTime(today.year, today.month, today.day + 1));
  }
  for (var i = 0; i < 7; i++) {
    if (RegExp('\\b${_weekdayWords[i]}\\b').hasMatch(lower)) {
      final back = (today.weekday - (i + 1)) % 7;
      days.add(DateTime(today.year, today.month, today.day - back));
    }
  }
  for (final match in RegExp(
    r'\b(\d{4})-(\d{2})-(\d{2})\b',
  ).allMatches(lower)) {
    days.add(
      DateTime(
        int.parse(match[1]!),
        int.parse(match[2]!),
        int.parse(match[3]!),
      ),
    );
  }
  final month = "(?<m>${_monthWords.join('|')})";
  final patterns = [
    RegExp('\\b(?<d>\\d{1,2})(st|nd|rd|th)? (of )?$month\\b'),
    RegExp('\\b$month (?<d>\\d{1,2})(st|nd|rd|th)?\\b'),
  ];
  for (final pattern in patterns) {
    for (final match in pattern.allMatches(lower)) {
      final dayNumber = int.parse(match.namedGroup('d')!);
      final monthIndex = _monthIndex(match.namedGroup('m')!);
      if (monthIndex == null || dayNumber < 1 || dayNumber > 31) continue;
      var date = DateTime(today.year, monthIndex, dayNumber);
      if (date.isAfter(today.add(const Duration(days: 60)))) {
        date = DateTime(today.year - 1, monthIndex, dayNumber);
      }
      days.add(date);
    }
  }
  if (days.isEmpty &&
      (lately || RegExp(r'\b(this|last) week\b').hasMatch(lower))) {
    final start = lower.contains('last week') ? 7 : 0;
    for (var back = start; back < start + 7; back++) {
      days.add(DateTime(today.year, today.month, today.day - back));
    }
  }
  return days.take(7).toList();
}

int? _monthIndex(String text) {
  for (var i = 0; i < 12; i++) {
    if (RegExp('^(${_monthWords[i]})\$').hasMatch(text)) return i + 1;
  }
  return null;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _two(int value) => value.toString().padLeft(2, '0');

/// ", due 2026-12-27 at 10:00" for a task with a time, ", due 2026-12-27,
/// no time" for one on a day with no hour, and nothing for one with no date.
String _due(McpLibrary library, McpTask task) => switch (library.dueOf(task)) {
  (:final day, time: final time?) =>
    ', due ${_iso(day)} at ${_two(time.minute ~/ 60)}:${_two(time.minute % 60)}',
  (:final day, time: null) => ', due ${_iso(day)}, no time',
  null => '',
};

/// ", repeats every Friday, next 2026-12-18" for a repeating task.
String _repeats(McpLibrary library, McpTask task) {
  final repeat = library.repeatOf(task);
  if (repeat == null) return '';
  return ', repeats ${repeat.rule.midSentence}, next ${_iso(repeat.next)}';
}

String _iso(DateTime day) => '${day.year}-${_two(day.month)}-${_two(day.day)}';

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _monthName(DateTime month) =>
    '${_monthNames[month.month - 1]} ${month.year}';

String _weekday(DateTime day) {
  const names = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  return names[day.weekday - 1];
}

String _clip(String text) {
  final line = text.trim().split('\n').first;
  return line.isEmpty
      ? 'Untitled'
      : line.length > 80
      ? '${line.substring(0, 80)}…'
      : line;
}
