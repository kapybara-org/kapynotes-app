// Store screenshots for 1.36.0 (KAPY-264, KAP-952): the January sample day
// the App Store, Google Play, the README and the site's 1.36.0 clips share,
// Friday 8 January 2027 at 10:15 in Lisbon, on an Android phone or tablet.
//
//   tool/store_shots.sh <emulator serial> <shot>
//
// runs one shot: it sets the emulator's clock, zone and status bar, then
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/store_shots_136_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false \
//     --dart-define=KAPYNOTES_DEVICE_SHOTS=<device> \
//     --dart-define=KAPYNOTES_STORE_SHOT=<shot>
//
// and the device's own screen lands as build/screenshots/<shot>-device.png.
// The library is website/scripts/capture/seed.py's on kapynotes (KAPY-261),
// the meetings its calendar_main.dart's, on the phone's own calendars, Work
// and Home, under "On this phone". No meeting carries a video link, so no
// other app's name is on screen, and the build offers no Google calendar,
// as a public build doesn't.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/meeting_brief.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/data/editor_workspace.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/recaps/recap_digest.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/recaps/recap_record.dart';
import 'package:kapy_notes/recaps/recap_story.dart';
import 'package:kapy_notes/ui/recaps/recap_story_view.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/calendar/calendar_fakes.dart';
import '../test/fake_kapy_ai.dart';
import '../test/recaps/recap_story_samples.dart';
import '../test/support/store_updates.dart';
import 'keyboard_support.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

const _shot = String.fromEnvironment('KAPYNOTES_STORE_SHOT');

/// Where a run takes every shot of a set in one file: `iphone` takes the
/// phone shots, `ipad` the iPad's, and `mac` or `windows` that computer's
/// window for the sign-off, in light.
const _set = String.fromEnvironment('KAPYNOTES_STORE_SET');

const _ipad = {
  'tab10-calendar',
  'tab10-meeting-note',
  'tab10-kapy-ai',
  'tab10-calculator',
  'tab10-tasks',
};

/// Whether this run takes a computer's window, which is in light.
final _computer =
    _set == 'mac' ||
    _set == 'windows' ||
    _shot.startsWith('mac-') ||
    _shot.startsWith('windows-');

/// Whether [name] is left out of this run.
bool _skip(String name) =>
    _shot != name &&
    !switch (_set) {
      'iphone' => name.startsWith('phone-'),
      'ipad' => _ipad.contains(name),
      'mac' => name.startsWith('mac-'),
      'windows' => name.startsWith('windows-'),
      _ => false,
    };

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'store-shots-136-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// Friday 8 January 2027, 10:15, the emulator's own clock in Lisbon.
final _now = DateTime(2027, 1, 8, 10, 15);

DateTime _at(int day, int hour, [int minute = 0]) =>
    DateTime(_now.year, _now.month, _now.day + day, hour, minute);

/// The [count]th weekday from today, back from today when negative.
DateTime _workday(int count, int hour, [int minute = 0]) {
  var day = 0;
  for (var left = count.abs(); left > 0;) {
    day += count.sign;
    if (_at(day, 0).weekday <= DateTime.friday) left--;
  }
  return _at(day, hour, minute);
}

// seed.py's library, its dates worked out for Fri 8 Jan by dated().
const _budget =
    'Lisbon trip budget\n'
    'Flights for two: €412\n'
    'Hotel: 9 nights × €128\n'
    'Food: €55 × 9\n'
    '\n'
    'Total\n'
    'Total in USD';
const _trip =
    'Lisbon trip\n'
    'Fri 15 to Sun 24 Jan. Four nights in Alfama, then five by the sea in '
    'Cascais.\n'
    'Sintra on Tuesday, the 9:10 train from Rossio.\n'
    '\n'
    '☐ Ask Ana which Sintra palace to skip\n'
    '☑ Renew passport before the trip\n'
    '☐ Book the Sintra train tickets\n'
    '\n'
    'Budget\n'
    'Flights: €412\n'
    'Hotel: 9 nights × €128\n'
    'Total';
const _arjunNote =
    'Call with Arjun\n'
    'Pricing page by Friday. He wants the annual plan shown first, and the '
    'invoice split across two months so the first one is smaller.\n'
    '☐ Send the deck\n'
    '☐ Ask billing about splitting the first invoice';

/// The library, newest first, each with when it was last written.
final List<(String, String, DateTime, bool)> _library = [
  ('budget', _budget, _at(0, 10, 8), false),
  ('trip', _trip, _at(0, 9, 15), false),
  (
    'quote',
    'Quote for the deck\nMonthly: 40 seats × \$12\n☐ Book the room',
    _at(-1, 16, 40),
    false,
  ),
  ('keys', 'Spare keys\nNadia has the spare set', _at(-1, 12, 5), false),
  (
    'pages',
    'Morning pages\nThree things: the deck, the renewal, the gym',
    _at(-1, 7, 30),
    false,
  ),
  (
    'renewal',
    'Renewal notes\nFor the call with Acme on Friday.\n'
        '☐ Renew the domain\n☐ Renew the van insurance',
    _at(-2, 9),
    false,
  ),
  ('pricing', 'Pricing ideas\n1,799 INR a seat', _at(-2, 15, 20), false),
  (
    'reading',
    'Reading list\nThe Overstory, Piranesi, Journey to Portugal',
    _at(-4, 21, 30),
    false,
  ),
  (
    'door',
    'Alfama flat\nDoor code 4821\nFlat 3B, keys in the lockbox\n'
        'by the tram stop',
    _at(-3, 20),
    true,
  ),
  (
    'gift',
    'Birthday surprise for Ana\nFado dinner at Tasca do Chico on the '
        '18th, and the azulejo tile she liked in Sintra.',
    _at(-3, 20, 10),
    true,
  ),
  (
    'insurance',
    'Travel insurance\nPolicy TRV-55-0193, emergency line '
        '+351 21 000 0000.',
    _at(-3, 20, 20),
    true,
  ),
];

const _pinned = ['budget', 'reading'];

const _readyAnswer =
    'Your **Call with Arjun** is at 11:00, in 45 minutes. He wants the annual '
    'plan shown first on the pricing page, which is due Friday, and the first '
    'invoice split across two months.\n\n'
    'You sent the deck this morning. Still open: Ask billing about splitting '
    'the first invoice. The seat numbers are in Quote for the deck: 40 seats '
    'at \$12 a month.';

// seed.py's voice note: a 31 s call with Ana about the Sintra day, written
// down and summed up on this phone.
const _voiceSegments = [
  (0, 4400, 'Okay, quick notes from the call with Ana about the Sintra day.'),
  (
    6200,
    9600,
    'She says do Pena Palace first thing, before the tour buses '
        'get there.',
  ),
  (11400, 13600, "And skip Monserrate if we're short on time."),
  (
    15400,
    20300,
    'The train from Rossio takes about forty minutes, so the '
        'nine ten gets us in before ten.',
  ),
  (
    22100,
    26600,
    'Lunch in the old town, then Quinta da Regaleira in the '
        'afternoon, and back in Lisbon by six.',
  ),
  (
    28400,
    31000,
    'Oh, and book the train tickets tonight. They sell out at '
        'weekends.',
  ),
];
const _voiceTitle = 'Sintra day plan with Ana';
const _voicePoints = [
  'Pena Palace first, before the tour buses',
  'Skip Monserrate if short on time',
  '9:10 train from Rossio, about 40 minutes',
  'Book the train tickets tonight',
];

final _work = CalendarInfo(
  kind: CalendarKind.android,
  accountId: deviceAccountId,
  id: 'work',
  name: 'Work',
  color: const Color(0xFF4F7DC9),
  group: 'On this phone',
);
final _home = CalendarInfo(
  kind: CalendarKind.android,
  accountId: deviceAccountId,
  id: 'home',
  name: 'Home',
  color: const Color(0xFF5FA071),
  group: 'On this phone',
);

const _ana = CalendarPerson(
  name: 'Ana Ribeiro',
  email: 'ana@kapynotes.com',
  response: CalendarResponse.accepted,
  self: true,
);
const _arjun = CalendarPerson(
  name: 'Arjun Mehta',
  email: 'arjun@kapynotes.com',
  response: CalendarResponse.accepted,
);
const _priya = CalendarPerson(
  name: 'Priya Nair',
  email: 'priya@kapynotes.com',
  response: CalendarResponse.accepted,
);
const _maya = CalendarPerson(
  name: 'Maya Chen',
  email: 'maya@kapynotes.com',
  response: CalendarResponse.accepted,
);

CalendarEvent _event(
  CalendarInfo calendar,
  String id,
  String title,
  DateTime start,
  Duration length, {
  List<CalendarPerson> people = const [],
  String? location,
}) => CalendarEvent(
  kind: calendar.kind,
  accountId: calendar.accountId,
  calendarId: calendar.id,
  eventId: id,
  title: title,
  start: start.toUtc(),
  end: start.add(length).toUtc(),
  location: location,
  organizer: people.isEmpty ? null : _ana,
  attendees: people.isEmpty ? const [] : [_ana, ...people],
  response: CalendarResponse.accepted,
);

/// calendar_main.dart's meetings, word for word, less the video links.
List<CalendarEvent> _meetings() => [
  for (var day = -7; day <= 14; day++)
    if (_at(day, 0).weekday <= DateTime.friday)
      _event(
        _work,
        'standup-$day',
        'Standup',
        _at(day, 9, 30),
        const Duration(minutes: 15),
        people: const [_arjun, _priya, _maya],
      ),
  _event(
    _work,
    'arjun',
    'Call with Arjun',
    _at(0, 11),
    const Duration(minutes: 45),
    people: const [_arjun],
  ),
  _event(
    _work,
    'design',
    'Design review',
    _workday(1, 15),
    const Duration(hours: 1),
    people: const [_maya, _priya],
  ),
  _event(
    _work,
    'maya',
    '1:1 with Maya',
    _workday(2, 10),
    const Duration(minutes: 30),
    people: const [_maya],
  ),
  _event(
    _work,
    'planning',
    'Quarterly planning',
    _workday(-1, 14),
    const Duration(hours: 2),
    people: const [_arjun, _priya, _maya],
    location: 'Room 4',
  ),
  _event(
    _home,
    'priya',
    'Lunch with Priya',
    _at(0, 13),
    const Duration(hours: 1),
    people: const [_priya],
    location: 'Time Out Market',
  ),
  _event(
    _home,
    'dentist',
    'Dentist',
    _workday(3, 17, 30),
    const Duration(minutes: 45),
  ),
  _event(
    _home,
    'flight',
    'Flight to Lisbon',
    _at(7, 8, 5),
    const Duration(hours: 3),
  ),
];

/// [base] with [chart] and [longestRun] for its days or months, so what its
/// cards count agrees with its chart.
RecapStory _withChart(
  RecapStory base,
  List<int> chart,
  int longestRun, {
  RecapPeriod? period,
  RecapCounts? counts,
}) {
  final record = base.record;
  final numbers = record.numbers;
  return RecapStory(
    record: RecapRecord(
      period: period ?? record.period,
      timeZone: 'Europe/Lisbon',
      firstWeekday: DateTime.monday,
      madeAt: _at(-7, 9),
      numbers: RecapNumbers(
        counts: counts ?? numbers.counts,
        done: numbers.done,
        open: numbers.open,
        chart: chart,
        longestRun: longestRun,
        topics: numbers.topics,
        previous: numbers.previous,
      ),
      fingerprint: record.fingerprint,
    ),
    lines: base.lines,
    open: base.open,
    colours: base.colours,
  );
}

/// December 2026: 98 notes over 29 of its 31 days, the 13th and the 26th
/// left out, so the longest run is 12 days.
final _december = _withChart(
  sampleMonth(),
  const [
    3, 4, 3, 3, 2, 3, 3, 4, 3, 5, 3, 3, 0, 3, 4, 3, 6, 3, 3, 4, 3, 5, //
    3, 2, 2, 0, 3, 4, 3, 4, 4,
  ],
  12,
  period: RecapPeriod.containing(
    DateTime(2026, 12, 15),
    RecapKind.month,
    firstWeekday: DateTime.monday,
  ),
  counts: const RecapCounts(
    notes: 98,
    tasksDone: 74,
    voiceNotes: 9,
    voiceMinutes: 200,
  ),
);

/// 2026: 412 notes over the twelve months, March the busiest and August the
/// quietest.
final _year = _withChart(sampleYear(), const [
  28, 31, 54, 36, 30, 44, 26, 22, 35, 33, 49, 24, //
], 23);

class _Day {
  _Day._(
    this.store,
    this.notes,
    this.days,
    this.prefs,
    this.library,
    this.calendars,
  );

  final _MemoryStore store;
  final NotesStore notes;
  final NoteDayStore days;
  final LayoutPrefs prefs;
  final TaskLibrary library;
  final CalendarSource calendars;

  static Future<_Day> create({String openNote = 'trip'}) async {
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    store.data['notes.v2'] = {
      'notes': [
        for (final (id, body, at, hidden) in _library)
          {
            'id': id,
            'body': body,
            'createdAt': at.millisecondsSinceEpoch,
            'updatedAt': at.millisecondsSinceEpoch,
            if (hidden) 'hiddenAt': at.millisecondsSinceEpoch,
          },
      ],
      'tombstones': <Object?>[],
    };
    store.data['pinnedNoteIds.v1'] = _pinned;
    // The phone opens on its notes, with the trip the one note open before,
    // so a note opened next has whole tab names beside it.
    store.data['phoneNoteOpen.v1'] = false;
    store.data['selectedNote.v1'] = openNote;
    store.data['recentlyOpenedNotes.v1'] = [openNote];
    // Twelve days of writing in a row, as the recaps count them.
    store.data['writingDays.v1'] = [
      for (var day = -11; day <= 0; day++) WritingStreak.dayOf(_at(day, 9)),
    ];
    store.data['howTasksWorks.v1'] = true;
    store.data['taskDetailsHint.v1'] = true;
    final prefs = LayoutPrefs(store)
      ..load()
      ..appearance = _computer ? AppearanceMode.light : AppearanceMode.dark
      ..spellCheckEnabled = false;
    final notes = NotesStore(store, now: () => _now);
    final days = NoteDayStore(store, now: () => _now);
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => _now,
    );
    await notes.load();
    await days.load();
    await library.load();
    await library.reconcileNow();

    final device =
        FakeDeviceCalendar(
            kind: CalendarKind.android,
            access: PermissionState.allowed,
          )
          ..list = [_work, _home]
          ..all = _meetings();
    final calendarPrefs = CalendarPrefs(store)..deviceCalendarsOn = true;
    final calendars = CalendarSource(
      prefs: calendarPrefs,
      tokens: CalendarTokenStore(MemorySecureStore()),
      device: device,
      providers: const [],
      signIn: FakeSignIn(),
      readerFor: (_) => FakeReader(const []),
      now: () => _now,
      probeKeyring: () async {},
    );
    return _Day._(store, notes, days, prefs, library, calendars);
  }

  TasksController get _tasks => TasksController(
    notes: notes,
    library: library,
    canEdit: (_) => true,
    now: () => _now,
  );

  /// Gives the open task [words] in [noteId] [minute] today, with a bell.
  void timeTask(String noteId, String words, int minute) {
    final tasks = _tasks;
    final item = tasks.openIn(noteId).firstWhere((t) => t.words == words);
    tasks.setTime(item, TaskTime(_at(0, 0), minute, alert: true));
  }

  /// Makes the open task [words] in [noteId] Do now.
  void doNow(String noteId, String words) {
    final tasks = _tasks;
    tasks.doNow(tasks.openIn(noteId).firstWhere((t) => t.words == words));
  }

  /// Ticks the open task [words] in [noteId], now.
  Future<void> tick(String noteId, String words) async {
    final tasks = _tasks;
    final item = tasks.openIn(noteId).firstWhere((t) => t.words == words);
    await tasks.setDone(item, done: true);
    await library.reconcileNow();
  }

  /// The note for Arjun's call as its Details would make it, for a layout
  /// whose Details differ from the phone's.
  Future<String> seedMeetingNote() async {
    final call = _meetings().firstWhere((e) => e.eventId == 'arjun');
    final note = notes.create(body: _arjunNote);
    days.setDay(note.id, _at(0, 0));
    days.setMeeting(note.id, meetingCopyOf(call));
    await library.reconcileNow();
    await tick(note.id, 'Send the deck');
    return note.id;
  }

  /// seed.py's voice note, the newest note, two minutes ago.
  String seedVoiceNote() {
    const anchor = NoteAttachmentRef.placeholder;
    const body = 'Call with Ana about Sintra\n$anchor';
    final at = _now.millisecondsSinceEpoch;
    final note = notes.create();
    notes.updateDocument(note.id, body, const [], [
      NoteVoiceRef(
        offset: body.indexOf(anchor),
        hash: 'sintra-call',
        key: Uint8List(32),
        bytes: 93000,
        durationMs: 31000,
        peaks: Uint8List.fromList([
          for (var i = 0; i < 100; i++) 40 + (i * 53 + i * i * 7) % 180,
        ]),
        transcript: VoiceTranscript(
          lang: 'en',
          engine: 'device',
          at: at,
          segments: [
            for (final (start, end, words) in _voiceSegments)
              TranscriptSegment(s: start, e: end, t: words),
          ],
        ),
        summary: VoiceSummary(
          engine: 'device',
          at: at,
          title: _voiceTitle,
          points: _voicePoints,
        ),
      ),
    ]);
    return note.id;
  }

  FakeKapyAi? kapyAi;

  /// [id] the one tab open.
  void onlyTab(String id) => store.data[EditorWorkspace.storeKey] = {
    'tabs': [
      {
        'panes': [id],
        'active': id,
      },
    ],
    'tab': 0,
  };

  Widget app() => KapyNotesApp(
    store: store,
    storeUpdates: quietStoreUpdates(store),
    notes: notes,
    rates: offlineRates(store),
    prefs: prefs,
    shortcuts: ShortcutPrefs(store)..load(),
    tasks: library,
    days: days,
    calendars: calendars,
    kapyAi: kapyAi,
  );
}

void main() {
  offlineBinding();

  setUp(
    () => CalendarRegion.debugOverride = const CalendarRegion(
      firstWeekday: DateTime.monday,
      use24Hour: true,
    ),
  );
  tearDown(() => CalendarRegion.debugOverride = null);

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<_Day> open(
    WidgetTester tester, {
    bool meetingNote = false,
    bool meetingTabOnly = false,
    bool timed = true,
    String openNote = 'trip',
  }) async {
    final day = await _Day.create(openNote: openNote);
    if (timed) day.timeTask('trip', 'Book the Sintra train tickets', 16 * 60);
    day.doNow('trip', 'Ask Ana which Sintra palace to skip');
    if (meetingNote) {
      final id = await day.seedMeetingNote();
      // Beside a panel on the 10" the meeting's note is the one tab, so no
      // other tab's name is cut.
      if (meetingTabOnly) day.onlyTab(id);
    }
    await tester.pumpWidget(day.app());
    await tester.pumpAndSettle(const Duration(seconds: 1));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return day;
  }

  /// The note for Arjun's call, made from its Details on the Calendar tab
  /// as a person makes one, with seed.py's lines in it; back on the tab.
  Future<String> meetingNote(WidgetTester tester, _Day day) async {
    if (key('note-back').evaluate().isNotEmpty) {
      await tap(tester, key('note-back'));
    }
    await tap(tester, key('bar-calendar'));
    await tap(tester, find.text('Call with Arjun'));
    await tap(tester, key('calendar-details-meeting-note'));
    final id = day.days.meetingNoteIds.single;
    day.notes.updateBody(id, _arjunNote);
    await day.library.reconcileNow();
    await tester.pumpAndSettle();
    await day.tick(id, 'Send the deck');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle(const Duration(seconds: 1));
    return id;
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(tester.takeException(), isNull, reason: name);
    await screenshot(name, device: true);
  }

  testWidgets('phone 1: the Calendar tab on today', (tester) async {
    final day = await open(tester);
    await meetingNote(tester, day);
    await tap(tester, key('note-back'));
    await tap(tester, key('bar-calendar'));
    expect(find.text('Standup'), findsWidgets);
    expect(find.text('Lunch with Priya'), findsOneWidget);
    await shot(tester, 'phone-calendar');
  }, skip: _skip('phone-calendar'));

  testWidgets('phone 2: the meeting note', (tester) async {
    final day = await open(tester);
    await meetingNote(tester, day);
    expect(key('note-meeting-line'), findsOneWidget);
    await shot(tester, 'phone-meeting-note');
  }, skip: _skip('phone-meeting-note'));

  /// Out of any note, onto the bar's [tab].
  Future<void> onTab(WidgetTester tester, String tab) async {
    if (key('note-back').evaluate().isNotEmpty) {
      await tap(tester, key('note-back'));
    }
    await tap(tester, key('bar-$tab'));
  }

  testWidgets('phone 3: When on a to-do', (tester) async {
    await open(tester, meetingNote: true, timed: false);
    await onTab(tester, 'tasks');
    // In view as Tasks opens: tapped where it is, so the page behind the
    // sheet stays at its top.
    await tester.tap(find.text('Book the Sintra train tickets'));
    await tester.pumpAndSettle();
    await tap(tester, key('task-time-row'));
    expect(key('when-sheet'), findsOneWidget);
    // 16:00 isn't one of the quick times: Other…'s wheel to 16, then
    // Other… again to fold the wheel, leaving 16:00 lit in its place.
    await tap(tester, key('when-time-other'));
    final hours =
        tester.widget<ListWheelScrollView>(key('when-wheel-hour')).controller!
            as FixedExtentScrollController;
    hours.jumpToItem(16);
    await tester.pumpAndSettle();
    final minutes =
        tester.widget<ListWheelScrollView>(key('when-wheel-minute')).controller!
            as FixedExtentScrollController;
    minutes.jumpToItem(0);
    await tester.pumpAndSettle();
    await tap(tester, key('when-time-other'));
    expect(find.textContaining('Remind me today at 16:00'), findsOneWidget);
    await shot(tester, 'phone-when');
  }, skip: _skip('phone-when'));

  testWidgets('phone 4: the notes, by day', (tester) async {
    await open(tester, meetingNote: true);
    await onTab(tester, 'notes');
    expect(find.text('Yesterday'), findsOneWidget);
    await shot(tester, 'phone-notes');
  }, skip: _skip('phone-notes'));

  testWidgets('phone 5: Tasks', (tester) async {
    await open(tester, meetingNote: true);
    await onTab(tester, 'tasks');
    await shot(tester, 'phone-tasks');
  }, skip: _skip('phone-tasks'));

  testWidgets('phone 8: the trip budget adding up', (tester) async {
    await open(tester, openNote: 'budget');
    await onTab(tester, 'notes');
    await tap(tester, find.text('Lisbon trip budget').first);
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);
    expect(find.textContaining('USD'), findsWidgets);
    await shot(tester, 'phone-calculator');
  }, skip: _skip('phone-calculator'));

  /// The day with Kapy AI's "Get me ready" chat about Arjun's call, its
  /// meeting, open to-do and the quote linked as the answer names them.
  Future<_Day> readyDay(
    WidgetTester tester, {
    bool meetingTabOnly = false,
  }) async {
    kapyAiAvailable = true;
    addTearDown(() => kapyAiAvailable = false);
    final day = await _Day.create();
    day.timeTask('trip', 'Book the Sintra train tickets', 16 * 60);
    day.doNow('trip', 'Ask Ana which Sintra palace to skip');
    final noteId = await day.seedMeetingNote();
    if (meetingTabOnly) day.onlyTab(noteId);
    final call = _meetings().firstWhere((e) => e.eventId == 'arjun');
    final billing = day._tasks
        .openIn(noteId)
        .firstWhere((t) => t.words.startsWith('Ask billing'));
    final answer = KapyMessage(
      id: 'ready',
      role: KapyRole.assistant,
      text: _readyAnswer,
      at: _now,
      model: KapyModel.cloud,
      matching: 2,
      read: [
        KapyNoteRef(noteId: noteId, title: 'Call with Arjun', edited: _now),
        KapyNoteRef(
          noteId: 'quote',
          title: 'Quote for the deck',
          edited: _at(-1, 16, 40),
        ),
      ],
    );
    final chat = KapyChat(
      id: 'ready',
      title: 'Call with Arjun',
      createdAt: _now,
      updatedAt: _now,
      model: KapyModel.cloud,
      messages: [
        KapyMessage(
          id: 'ask',
          role: KapyRole.user,
          text: 'Get me ready for my call with Arjun',
          at: _now,
        ),
        answer,
      ],
    );
    day.kapyAi = FakeKapyAi(pro: true)
      ..set(model: KapyModel.cloud, chats: [chat], current: chat)
      ..links['ready'] = [
        KapyLink(KapyLinkKind.meeting, call.key, 'Call with Arjun'),
        KapyLink(KapyLinkKind.task, billing.id, billing.words),
        const KapyLink(KapyLinkKind.note, 'quote', 'Quote for the deck'),
      ];
    await tester.pumpWidget(day.app());
    await tester.pumpAndSettle(const Duration(seconds: 1));
    return day;
  }

  testWidgets('phone 6: Kapy AI gets you ready for the call', (tester) async {
    await readyDay(tester);
    // Kapy AI reads only meetings a calendar view has read, as after a look
    // at the day.
    await onTab(tester, 'calendar');
    // The ask bar's Chats lists the chats (KAP-1000); the one about the
    // call opens as a person opens it.
    await tap(tester, key('kapy-ask-bar'));
    await tap(tester, key('kapy-ask-chats'));
    await tap(tester, key('kapy-ai-chat-ready'));
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);
    expect(
      find.textContaining('in 45 minutes', findRichText: true),
      findsOneWidget,
    );
    // The meeting already has its note, so the answer offers to open it.
    expect(find.text('Open note'), findsOneWidget);
    await shot(tester, 'phone-kapy-ai');
  }, skip: _skip('phone-kapy-ai'));

  testWidgets('phone 7: a voice note, written down and summed up', (
    tester,
  ) async {
    final day = await _Day.create();
    day.timeTask('trip', 'Book the Sintra train tickets', 16 * 60);
    day.doNow('trip', 'Ask Ana which Sintra palace to skip');
    day.seedVoiceNote();
    await tester.pumpWidget(day.app());
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await onTab(tester, 'notes');
    await tap(tester, find.text('Call with Ana about Sintra').first);
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);
    await tap(
      tester,
      find.descendant(
        of: find.byType(NoteVoiceChip),
        matching: find.text(_voiceTitle),
      ),
    );
    expect(find.byType(VoiceNoteView), findsOneWidget);
    // The starters lead with posts for other apps by name; along to the
    // ones that are the app's own.
    await tester.drag(key('voice-ask-starters'), const Offset(-1500, 0));
    await tester.pumpAndSettle();
    await shot(tester, 'phone-voice');
  }, skip: _skip('phone-voice'));

  /// The sign-off's computer window: the Calendar page in Week, in light,
  /// 1280 by 800 on a Mac, with its calendars, and 1200 by 680 on Windows
  /// without the list, since a Windows computer's only calendar is Outlook,
  /// which no Google Play or App Store shot names.
  for (final computer in ['mac', 'windows']) {
    testWidgets('$computer: the Calendar page in Week, in light', (
      tester,
    ) async {
      if (Platform.isMacOS || Platform.isWindows) {
        await windowManager.ensureInitialized();
        await windowManager.setSize(
          computer == 'mac' ? const Size(1280, 800) : const Size(1200, 680),
        );
        await windowManager.center();
        // As the app's own start sets it (main.dart's _configureWindow): the
        // toolbar row is the title bar.
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: true,
        );
        await windowManager.focus();
      }
      await open(tester, meetingNote: true, meetingTabOnly: true);
      await tap(tester, key('rail-calendar'));
      if (key('calendar-view-week').evaluate().isNotEmpty) {
        await tap(tester, key('calendar-view-week'));
      }
      // The list beside the page: shown on a Mac, hidden on Windows. Its
      // buttons sit in the toolbar row, which is the window's title bar, so
      // they are pressed rather than tapped through the window's drag area.
      final toggle = computer == 'mac' ? 'page-show-list' : 'sidebar-hide';
      if (key(toggle).evaluate().isNotEmpty) {
        (tester.widget(key(toggle)) as dynamic).onPressed();
        await tester.pumpAndSettle();
      }
      expect(find.text('Lunch with Priya'), findsWidgets);
      if (computer == 'windows') {
        expect(find.textContaining('Outlook').hitTestable(), findsNothing);
        expect(find.text('Work').hitTestable(), findsNothing);
      }
      await shot(tester, '$computer-calendar');
    }, skip: _skip('$computer-calendar'));
  }

  /// [story] opened over a bare page, moved on to its card [card] (from
  /// zero) by a tap on the right of the card, as a person moves on.
  Future<void> recap(WidgetTester tester, RecapStory story, int card) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: KapyTheme.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showRecapStory(
                  context,
                  story: story,
                  actions: RecapStoryActions(
                    saveAsNote: (_) {},
                    shareImage: (_, _, _) async {},
                    onRemake: () {},
                    remakeCredits: 0,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    for (var i = 0; i < card; i++) {
      final rect = tester.getRect(find.byType(RecapStoryView));
      await tester.tapAt(
        Offset(rect.left + rect.width * 0.8, rect.top + rect.height * 0.19),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
    }
    expect(tester.takeException(), isNull);
  }

  testWidgets('phone 9: December, the days written', (tester) async {
    await recap(tester, _december, 1);
    expect(find.text('Days you wrote'), findsOneWidget);
    await screenshot('phone-recap-month', device: true);
  }, skip: _skip('phone-recap-month'));

  testWidgets('phone 9: 2026 in numbers', (tester) async {
    await recap(tester, _year, 1);
    expect(find.text('Your year in numbers'), findsOneWidget);
    await screenshot('phone-recap-year', device: true);
  }, skip: _skip('phone-recap-year'));

  /// The rail's [space] on the 10", or the touch rail's on the 7".
  Future<void> onRail(WidgetTester tester, String space) => tap(
    tester,
    key('rail-$space').evaluate().isNotEmpty
        ? key('rail-$space')
        : key('touch-rail-$space'),
  );

  Future<void> keyboardDown(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await settleKeyboard(tester, up: false);
  }

  /// [title] opened from the notes list, with the list shown beside it on
  /// the 10" and the keyboard down.
  Future<void> openNote(WidgetTester tester, String title) async {
    await onRail(tester, 'notes');
    if (key('page-show-list').evaluate().isNotEmpty) {
      await tap(tester, key('page-show-list'));
    }
    // Tapped where it is, so the list stays at its top.
    await tester.tap(find.text(title).first);
    await tester.pumpAndSettle();
    await keyboardDown(tester);
  }

  for (final size in ['tab10', 'tab7']) {
    // The 10" has the meeting's note beside the day in the calendar panel.
    // The 7", a phone to the app, has no panel: its notes, by day, beside
    // the meeting's note.
    testWidgets('$size 2: the meeting note beside the day', (tester) async {
      final tablet = size == 'tab10';
      await open(tester, meetingNote: true, meetingTabOnly: tablet);
      await openNote(tester, 'Call with Arjun');
      if (tablet) {
        await tap(tester, key('page-calendar'));
        await keyboardDown(tester);
        expect(key('calendar-panel-now'), findsOneWidget);
        expect(find.text('Lunch with Priya'), findsOneWidget);
      } else {
        expect(find.text('Yesterday'), findsOneWidget);
      }
      expect(key('note-meeting-line'), findsOneWidget);
      await shot(tester, '$size-meeting-note');
    }, skip: _skip('$size-meeting-note'));

    testWidgets('$size 3: Kapy AI beside the note', (tester) async {
      await readyDay(tester, meetingTabOnly: true);
      // Kapy AI reads only meetings a calendar view has read.
      await onRail(tester, 'calendar');
      await openNote(tester, 'Call with Arjun');
      await tap(tester, key('page-kapy-ai'));
      expect(key('kapy-ai-panel'), findsOneWidget);
      await keyboardDown(tester);
      expect(
        find.textContaining('in 45 minutes', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Open note'), findsOneWidget);
      await shot(tester, '$size-kapy-ai');
    }, skip: _skip('$size-kapy-ai'));

    testWidgets('$size 4: the trip budget adding up', (tester) async {
      await open(tester, openNote: 'budget');
      await openNote(tester, 'Lisbon trip budget');
      expect(find.textContaining('USD'), findsWidgets);
      await shot(tester, '$size-calculator');
    }, skip: _skip('$size-calculator'));

    testWidgets('$size 5: Tasks', (tester) async {
      await open(tester, meetingNote: true);
      await onRail(tester, 'tasks');
      await keyboardDown(tester);
      await shot(tester, '$size-tasks');
    }, skip: _skip('$size-tasks'));

    testWidgets('$size 1: the Calendar page in Week', (tester) async {
      await open(tester, meetingNote: true);
      // The 10" has the tablet's rail; the 7" on its side, too short for
      // that, has the touch rail.
      await tap(
        tester,
        key('rail-calendar').evaluate().isNotEmpty
            ? key('rail-calendar')
            : key('touch-rail-calendar'),
      );
      if (key('calendar-view-week').evaluate().isNotEmpty) {
        await tap(tester, key('calendar-view-week'));
        if (key('page-show-list').evaluate().isNotEmpty) {
          await tap(tester, key('page-show-list'));
        }
      } else {
        // A 7" on its side is no tablet to the app (its short side is under
        // 720), so it has the phone's Calendar beside a note, and no Week:
        // the day, with the meeting's note open beside it.
        await tap(tester, find.text('Call with Arjun').at(1));
        expect(key('note-meeting-line'), findsOneWidget);
        FocusManager.instance.primaryFocus?.unfocus();
        await settleKeyboard(tester, up: false);
        await tester.drag(find.text('Lunch with Priya'), const Offset(0, 800));
        await tester.pumpAndSettle();
      }
      expect(find.text('Lunch with Priya'), findsOneWidget);
      await shot(tester, '$size-calendar');
    }, skip: _skip('$size-calendar'));
  }
}
