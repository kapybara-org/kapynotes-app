// The screens inside the 1.42.0 store pictures (KAPY-383, KAP-1100): the day
// on the new home page, Friday 8 January 2027 at 10:15 in Lisbon, in light
// (Hidden Notes in dark).
//
//   tool/store_shots.sh <emulator serial> <phone|tab10|tab7> [captures]
//
// The device's own screen lands as
// build/screenshots/<form>-<capture>-device.png.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/talk_in_build.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/note_image_view.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/calendar/calendar_fakes.dart';
import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'keyboard_support.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';
import 'store_shots_142_art.dart';

/// Which device this run is on, and so which screens it takes.
const _form = String.fromEnvironment(
  'KAPYNOTES_STORE_SET',
  defaultValue: 'phone',
);

/// One capture, or several with commas between them; every one when empty.
const _only = String.fromEnvironment('KAPYNOTES_STORE_SHOT');

const _tablet = {'calendar', 'tasks', 'trip', 'kapy-ai'};
const _phone = {
  'calendar',
  'tasks',
  'voice',
  'voice-summary',
  'trip',
  'kapy-ai',
  'meeting-note',
  'private',
};
const _captures = {
  'phone': _phone,
  'iphone': {..._phone, 'diary', 'month'},
  'ipad': _tablet,
  'tab10': _tablet,
  'tab7': _tablet,
  'mac': {'mac-meeting', 'mac-calendar'},
};

final _computer = _form == 'mac';
final _short = _form == 'tab10' || _form == 'tab7';
final _shortRead = _form == 'tab7' ? 300.0 : 174.0;

bool _skip(String capture) =>
    !_captures[_form]!.contains(capture) ||
    (_only.isNotEmpty && !_only.split(',').contains(capture));

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'store-shots-142-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// Friday 8 January 2027, 10:15, the device's own clock in Lisbon.
final _now = DateTime(2027, 1, 8, 10, 15);

DateTime _at(int day, int hour, [int minute = 0]) =>
    DateTime(_now.year, _now.month, _now.day + day, hour, minute);

const _file = NoteAttachmentRef.placeholder;

const _trip =
    'Lisbon trip\n'
    '15–24 January. Nine nights by the sea.\n'
    '$_file\n'
    '$_file\n'
    'Take the yellow tram up the hill.\n'
    '\n'
    '☐ Book the flights\n'
    '☐ Pack our bags\n'
    '☐ Book the Sintra train tickets\n'
    '\n'
    'Flights: €412\n'
    'Hotel: 9 nights × €128\n'
    'Total';

const _diary =
    'My day\n'
    'Long walk home along the river. Called Mum on the way.\n'
    '$_file\n'
    '$_file';

const _meeting = 'Call with Arjun\n$_file\n';

/// The notes: id, text, when last changed, the day each is on, and whether it
/// is hidden. Tasks are listed with the longest unchanged note's first.
final List<(String, String, DateTime, int, bool)> _library = [
  ('trip', _trip, _at(0, 9, 50), 0, false),
  ('home', 'Home\n☐ Water the plants\n☐ Buy flowers', _at(0, 9, 40), -2, false),
  (
    'groceries',
    'Groceries\n☐ Pick up groceries\nOat milk, bread, lemons, coffee.',
    _at(0, 9, 30),
    -1,
    false,
  ),
  (
    'birthday',
    'Ana’s birthday\n☐ Order Ana’s cake\nCandles, and the blue balloons.',
    _at(0, 9, 20),
    0,
    false,
  ),
  (
    'packing',
    'Packing list\nPassports\nSwimsuits\nWalking shoes\nPhone charger',
    _at(-1, 20, 10),
    -1,
    false,
  ),
  ('diary', _diary, _at(-1, 19, 40), -1, false),
  ('arjun', _meeting, _at(-1, 11, 50), -1, false),
  (
    'books',
    'Book club\nOur next one is on the 20th, at Maya’s.',
    _at(-2, 21),
    -2,
    false,
  ),
  (
    'dinners',
    'Dinner ideas\nRisotto on Monday, soup on Wednesday.',
    _at(-3, 18, 30),
    -3,
    false,
  ),
  (
    'door',
    'Alfama flat\nDoor code 4821\nFlat 3B, keys in the lockbox by the tram stop.',
    _at(-4, 12),
    -4,
    true,
  ),
  (
    'gift',
    'Birthday surprise for Ana\nThe blue scarf from the market.',
    _at(-5, 17),
    -5,
    true,
  ),
];

/// Tags: name, colour, and the notes that carry it. A task's dot is its
/// note's tag colour.
List<(String, String, List<String>)> get _tags => [
  ('Family', 'teal', ['birthday']),
  ('Home', 'mustard', ['groceries', 'home', 'dinners']),
  ('Travel', 'teal', ['trip', 'packing']),
  ('Work', 'slate', ['arjun']),
];

final _apple = Platform.isIOS || Platform.isMacOS;
final _kind = _apple ? CalendarKind.apple : CalendarKind.android;

CalendarInfo _calendar(String id, String name, int colour) => CalendarInfo(
  kind: _kind,
  accountId: deviceAccountId,
  id: id,
  name: name,
  color: Color(colour),
  group: _apple ? 'iCloud' : 'On this phone',
);

final _home = _calendar('home', 'Home', 0xFF4F7DC9);
final _family = _calendar('family', 'Family', 0xFF9B6BAF);
final _school = _calendar('school', 'School', 0xFF44709E);
final _weekend = _calendar('weekend', 'Weekend', 0xFF3F9B70);
final _films = _calendar('films', 'Films', 0xFFA25E91);
final _friends = _calendar('friends', 'Friends', 0xFFC4953A);
final _work = _calendar('work', 'Work', 0xFF5B8FD6);

const _ana = CalendarPerson(
  name: 'Ana Ribeiro',
  email: 'ana@kapynotes.com',
  self: true,
  response: CalendarResponse.accepted,
);
const _arjun = CalendarPerson(
  name: 'Arjun Mehta',
  email: 'arjun@kapynotes.com',
  response: CalendarResponse.accepted,
);

CalendarEvent _event(
  CalendarInfo calendar,
  String id,
  String title,
  DateTime start,
  int minutes, {
  List<CalendarPerson> people = const [],
}) => CalendarEvent(
  kind: calendar.kind,
  accountId: calendar.accountId,
  calendarId: calendar.id,
  eventId: id,
  title: title,
  start: start.toUtc(),
  end: start.add(Duration(minutes: minutes)).toUtc(),
  organizer: people.isEmpty ? null : _ana,
  attendees: people.isEmpty ? const [] : [_ana, ...people],
  response: CalendarResponse.accepted,
);

CalendarEvent _allDay(
  CalendarInfo calendar,
  String id,
  String title,
  int from, [
  int days = 1,
]) => CalendarEvent(
  kind: calendar.kind,
  accountId: calendar.accountId,
  calendarId: calendar.id,
  eventId: id,
  title: title,
  start: DateTime.utc(_now.year, _now.month, _now.day + from),
  end: DateTime.utc(_now.year, _now.month, _now.day + from + days),
  allDay: true,
  response: CalendarResponse.accepted,
);

/// The home page's week of 4 to 10 January, with the call with Arjun on the
/// Thursday, and the weeks around it for the month.
List<CalendarEvent> _events() => [
  _event(_home, 'walk-mon', 'Walk', _at(-4, 9, 30), 15),
  _event(_home, 'yoga', 'Yoga', _at(-3, 9, 30), 15),
  _event(_family, 'dentist', 'Dentist', _at(-2, 8, 45), 30),
  _event(_home, 'run-wed', 'School run', _at(-2, 9, 30), 15),
  _event(_home, 'gym-wed', 'Gym', _at(-2, 14), 60),
  _event(_home, 'gym-thu', 'Gym', _at(-1, 9, 30), 15),
  _event(_work, 'arjun', 'Call with Arjun', _at(-1, 11), 45, people: [_arjun]),
  _allDay(_family, 'birthday', 'Ana’s birthday', 0),
  _event(_home, 'walk', 'Morning walk', _at(0, 9, 30), 15),
  _event(_home, 'mum', 'Call Mum', _at(0, 11), 45),
  _event(_family, 'priya', 'Lunch with Priya', _at(0, 13), 60),
  _event(_school, 'pickup', 'School pickup', _at(0, 15), 60),
  _event(_weekend, 'market', 'Farmers’ market', _at(1, 9), 60),
  _event(_films, 'cinema', 'Cinema', _at(1, 14, 30), 60),
  _event(_friends, 'brunch', 'Brunch', _at(2, 11), 60),
  for (final week in [-7, 7, 14]) ...[
    _event(_home, 'yoga$week', 'Yoga', _at(week - 3, 9, 30), 45),
    _event(_home, 'gym$week', 'Gym', _at(week - 1, 9, 30), 60),
  ],
  _event(_family, 'club', 'Book club', _at(12, 19), 90),
  _allDay(_weekend, 'lisbon', 'Lisbon', 7, 10),
  _event(_weekend, 'flight', 'Flight to Lisbon', _at(7, 8, 5), 180),
];

/// The call as the computer that recorded it wrote it down.
NoteMeetingRef _callRecording() => NoteMeetingRef(
  offset: _meeting.indexOf(_file),
  hash: '${NoteMeetingRef.hashPrefix}20270107T110000-a9ee088e',
  key: Uint8List(32),
  startedAt: _at(-1, 11).millisecondsSinceEpoch,
  durationMs: 44 * 60000,
  stage: MeetingNoteStage.done,
  device: 'studio-mac',
  transcript: VoiceTranscript(
    lang: 'en',
    engine: 'device',
    at: _at(-1, 11, 45).millisecondsSinceEpoch,
    segments: [
      for (final (minute, speaker, words) in const [
        (1, 0, 'I need the new pricing page by Friday.'),
        (3, 0, 'Put the annual plan first.'),
        (16, 1, 'Can we split the first invoice across two months?'),
        (17, 0, 'Yes, let’s do that.'),
        (41, 1, 'I’ll send you the deck and ask billing about it.'),
      ])
        TranscriptSegment(
          s: minute * 60000,
          e: minute * 60000 + 5000,
          t: words,
          speaker: speaker,
        ),
    ],
  ),
  outline: MeetingOutline(
    engine: 'cloud',
    at: _at(-1, 11, 45).millisecondsSinceEpoch,
    summary:
        'Arjun needs the new pricing page by Friday, with the annual plan '
        'first.',
    decisions: const [
      MeetingMoment(17 * 60000, 'The first invoice is split across two months'),
    ],
    todos: const [
      MeetingTodo('Send the deck', who: 'You'),
      MeetingTodo('Ask billing about splitting the first invoice', who: 'You'),
    ],
    timeline: const [
      MeetingMoment(0, 'The new pricing page'),
      MeetingMoment(16 * 60000, 'Splitting the first invoice'),
      MeetingMoment(41 * 60000, 'What happens next'),
    ],
  ),
);

NoteVoiceRef _voice({
  required int offset,
  required String hash,
  required String title,
  required List<(int, int, String)> words,
  required List<String> points,
}) => NoteVoiceRef(
  offset: offset,
  hash: hash,
  key: Uint8List(32),
  bytes: words.last.$2 * 3,
  durationMs: words.last.$2,
  peaks: Uint8List.fromList([
    for (var i = 0; i < 100; i++) 40 + (i * 53 + i * i * 7) % 180,
  ]),
  transcript: VoiceTranscript(
    lang: 'en',
    engine: 'device',
    at: _now.millisecondsSinceEpoch,
    segments: [
      for (final (start, end, said) in words)
        TranscriptSegment(s: start, e: end, t: said),
    ],
  ),
  summary: VoiceSummary(
    engine: 'device',
    at: _now.millisecondsSinceEpoch,
    title: title,
    points: points,
  ),
);

const _tipsTitle = 'Ana’s tips';
const _tips = [
  (0, 4000, 'Okay, a few tips before you go.'),
  (6000, 11500, 'Take tram 28 early, it gets full by ten.'),
  (13500, 20000, 'Have a custard tart in Belém, then walk down to the river.'),
  (22000, 27500, 'Give Sintra a whole day, and book the train first.'),
  (29500, 34500, 'The sea is cold in January, so just walk beside it.'),
  (36500, 42000, 'And bring good shoes. Everything is up or down.'),
];
const _tipsPoints = [
  'Take tram 28 early, before ten',
  'A custard tart in Belém, then the river',
  'A whole day for Sintra, train booked first',
  'Bring good shoes for the hills',
];

const _question = 'What did I promise Arjun?';
const _answer =
    'Two things, on your call yesterday:\n\n'
    '- [ ] Send the deck\n'
    '- [ ] Ask billing about splitting the first invoice\n\n'
    'He needs the new pricing page today, with the annual plan first.';

FakeKapyAi _kapyAi() {
  final chat = KapyChat(
    id: 'promise',
    title: 'Call with Arjun',
    createdAt: _now,
    updatedAt: _now,
    model: KapyModel.cloud,
    messages: [
      KapyMessage(id: 'ask', role: KapyRole.user, text: _question, at: _now),
      KapyMessage(
        id: 'promise',
        role: KapyRole.assistant,
        text: _answer,
        at: _now,
        model: KapyModel.cloud,
        credits: 1,
        // Asked from the home screen, so the answer looked the note up.
        matching: 1,
        looked: true,
        read: [
          KapyNoteRef(
            noteId: 'arjun',
            title: 'Call with Arjun',
            edited: _at(-1, 11, 50),
          ),
        ],
      ),
    ],
  );
  return FakeKapyAi(pro: true)
    ..set(model: KapyModel.cloud, chats: [chat], current: chat);
}

/// The library, seeded, and the app over it.
Future<Widget> _app({required AppearanceMode look, required bool week}) async {
  var clock = _now;
  final store = _MemoryStore();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  store.data[Onboarding.setupKey] = true;
  store.data['notes.v2'] = {
    'notes': [
      for (final (id, body, at, _, hidden) in _library)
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
  store.data['phoneNoteOpen.v1'] = false;
  store.data['selectedNote.v1'] = 'trip';
  store.data['recentlyOpenedNotes.v1'] = ['trip'];
  store.data['writingDays.v1'] = [
    for (var day = -4; day <= 0; day++) WritingStreak.dayOf(_at(day, 9)),
  ];
  store.data['howTasksWorks.v1'] = true;
  store.data['taskDetailsHint.v1'] = true;

  final blobs = BlobStore(
    directory: await Directory.systemTemp.createTemp('store-shots'),
  );
  final prefs = LayoutPrefs(store)
    ..load()
    ..appearance = look
    ..spellCheckEnabled = false
    ..hiddenFolderVisible = true
    ..phoneWeekShown = week;
  final notes = NotesStore(store, now: () => clock, blobs: blobs);
  final days = NoteDayStore(store, now: () => _now);
  final library = TaskLibrary(
    notes: notes,
    store: store,
    storage: MemoryDocStorage(),
    now: () => _now,
  );
  final tags = TagStore(store, now: () => _now);
  await notes.load();
  await days.load();
  await tags.load();

  final tram = await blobs.put(tramWebp, extension: '.webp');
  final river = await blobs.put(riverWebp, extension: '.webp');
  void attach(String id, List<NoteAttachmentRef> files) {
    final (_, body, at, _, _) = _library.firstWhere((n) => n.$1 == id);
    clock = at;
    notes.updateDocument(id, body, const [], files);
  }

  attach('trip', [
    NoteImageRef(
      offset: _trip.indexOf(_file),
      hash: tram,
      key: Uint8List(32),
      mime: 'image/webp',
      width: tramWidth,
      height: tramHeight,
      bytes: tramWebp.length,
      // An Android tablet on its side is short: the picture at Medium, a
      // choice in its own menu, leaves room for the sums.
      widthFactor: _short ? noteImageSizeChoices['Medium']! : 1,
    ),
    _voice(
      offset: _trip.lastIndexOf(_file),
      hash: 'anas-tips',
      title: _tipsTitle,
      words: _tips,
      points: _tipsPoints,
    ),
  ]);
  attach('diary', [
    NoteImageRef(
      offset: _diary.indexOf(_file),
      hash: river,
      key: Uint8List(32),
      mime: 'image/webp',
      width: riverWidth,
      height: riverHeight,
      bytes: riverWebp.length,
    ),
    _voice(
      offset: _diary.lastIndexOf(_file),
      hash: 'walk-home',
      title: 'On the way home',
      words: const [
        (0, 9000, 'Cold and clear by the water. I want to do this more.'),
        (9000, 18000, 'Mum sounded happy. Call her again on Sunday.'),
      ],
      points: const ['A cold, clear walk', 'Call Mum again on Sunday'],
    ),
  ]);
  attach('arjun', [_callRecording()]);
  clock = _now;

  for (final (id, _, _, day, _) in _library) {
    days.setDay(id, _at(day, 0));
  }
  for (final (name, colour, noteIds) in _tags) {
    final tag = tags.create(name)!;
    tags.recolour(tag.id, colour);
    for (final id in noteIds) {
      tags.addTag(id, tag.id);
    }
  }
  final events = _events();
  days.setMeeting(
    'arjun',
    meetingCopyOf(events.firstWhere((e) => e.eventId == 'arjun')),
  );

  await library.load();
  await library.reconcileNow();
  TasksController tasks(DateTime at) => TasksController(
    notes: notes,
    library: library,
    canEdit: (_) => true,
    now: () => at,
  );
  Future<void> change(
    String note,
    String words, {
    required DateTime at,
    TaskTime? time,
    bool takeOff = false,
    bool done = false,
    bool pick = false,
  }) async {
    final controller = tasks(at);
    final item = controller.openIn(note).firstWhere((t) => t.words == words);
    if (time != null || takeOff) controller.setTime(item, time);
    if (pick) controller.doNow(item);
    if (done) {
      await controller.setDone(
        controller.openIn(note).firstWhere((t) => t.words == words),
        done: true,
      );
    }
    await library.reconcileNow();
  }

  // Ticked on the Thursday, so it is not one of today's.
  await change(
    'home',
    'Buy flowers',
    at: _at(-1, 12),
    time: TaskTime(_at(-1, 0), 12 * 60, alert: false),
    done: true,
  );
  // Ticked this morning: the "1 of 6 done". Its evening time keeps it below
  // the day on screen in the calendar.
  await change(
    'trip',
    'Book the flights',
    at: _now,
    time: TaskTime(_at(0, 0), 20 * 60, alert: false),
    done: true,
  );
  await change('trip', 'Pack our bags', at: _now, takeOff: true);
  await change(
    'groceries',
    'Pick up groceries',
    at: _now,
    time: TaskTime(_at(0, 0), 16 * 60 + 30, alert: false),
  );
  await change(
    'trip',
    'Book the Sintra train tickets',
    at: _now,
    time: TaskTime(_at(0, 0), 14 * 60, alert: true),
    pick: true,
  );

  final calendars = CalendarSource(
    prefs: CalendarPrefs(store)..deviceCalendarsOn = true,
    tokens: CalendarTokenStore(MemorySecureStore()),
    device: FakeDeviceCalendar(kind: _kind, access: PermissionState.allowed)
      ..list = [_home, _family, _school, _weekend, _films, _friends, _work]
      ..all = events,
    providers: const [],
    signIn: FakeSignIn(),
    readerFor: (_) => FakeReader(const [], const {}),
    now: () => _now,
    probeKeyring: () async {},
  );

  // Hidden Notes with a PIN set, as on a device with no screen lock of its
  // own: the box asking for it is the app's.
  final keychain = MemorySecureStore();
  keychain.entries[DefaultHiddenNotesGate.credentialKey] = jsonEncode({
    'v': 1,
    'method': 'pin',
    'salt': base64Encode(Uint8List(16)),
    'verifier': base64Encode(Uint8List(32)),
  });

  return KapyNotesApp(
    store: store,
    storeUpdates: quietStoreUpdates(store),
    notes: notes,
    rates: offlineRates(store),
    prefs: prefs,
    shortcuts: ShortcutPrefs(store)..load(),
    tasks: library,
    days: days,
    calendars: calendars,
    tags: tags,
    kapyAi: _kapyAi(),
    hiddenNotesGate: DefaultHiddenNotesGate(
      store: keychain,
      useSystemAuthentication: false,
    ),
  );
}

void main() {
  offlineBinding();

  setUp(() {
    // A phone's or tablet's store build has no talking with Kapy
    // (packaging/release.sh's KAPYNOTES_TALK=false); a computer keeps it.
    talkInBuild = _computer;
    CalendarRegion.debugOverride = const CalendarRegion(
      firstWeekday: DateTime.monday,
      use24Hour: true,
    );
    kapyAiAvailable = true;
  });
  tearDown(() {
    CalendarRegion.debugOverride = null;
    kapyAiAvailable = false;
  });

  Finder key(String name) => find.byKey(ValueKey(name));

  bool there(Finder finder) => finder.evaluate().isNotEmpty;

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> keyboardDown(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    // Put away too where nothing holds the focus it was raised for.
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    await settleKeyboard(tester, up: false);
  }

  /// A computer's window at 1280 by 800; the toolbar row is its title bar.
  Future<void> window() async {
    if (!_computer) return;
    await windowManager.ensureInitialized();
    await windowManager.setTitleBarStyle(
      TitleBarStyle.hidden,
      windowButtonVisibility: true,
    );
    await windowManager.setSize(const Size(1280, 800));
    await windowManager.center();
    await windowManager.focus();
  }

  /// A Mac can keep drawing at its old size after a window is resized under a
  /// test, and then shows nothing drawn at any other. So the window is resized
  /// again, with the app on screen, until the app hears of it.
  Future<void> fit(WidgetTester tester) async {
    if (!_computer) return;
    Future<void> settle() async {
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    for (var attempt = 0; attempt < 5; attempt++) {
      final wanted = const Size(1280, 800) * tester.view.devicePixelRatio;
      await logLine(
        'window, try $attempt: the app draws ${tester.view.physicalSize} '
        'at ${tester.view.devicePixelRatio}x, the window is '
        '${await windowManager.getBounds()} on ${tester.view.display.size}',
      );
      if (tester.view.physicalSize == wanted) return;
      for (final height in [760.0, 800.0]) {
        await windowManager.setSize(Size(1280, height));
        await settle();
      }
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: true,
      );
      await settle();
    }
  }

  Future<void> open(
    WidgetTester tester, {
    AppearanceMode look = AppearanceMode.light,
    bool week = true,
  }) async {
    await window();
    await tester.pumpWidget(await _app(look: look, week: week));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await fit(tester);
    await keyboardDown(tester);
    expect(tester.takeException(), isNull);
  }

  /// Out of any note, onto Notes, Tasks or the Calendar.
  Future<void> space(WidgetTester tester, String name) async {
    if (there(key('note-back'))) await tap(tester, key('note-back'));
    for (final prefix in ['bar', 'rail', 'touch-rail']) {
      if (there(key('$prefix-$name'))) {
        await tap(tester, key('$prefix-$name'));
        return;
      }
    }
    fail('No way to $name on this screen');
  }

  /// Presses a toolbar button that may sit in a window's title bar. The list
  /// button is left alone while the list already shows.
  Future<void> press(WidgetTester tester, String name) async {
    if (!there(key(name))) return;
    final button = tester.widget(key(name)) as dynamic;
    if (name == 'page-show-list' && '${button.tooltip}'.startsWith('Hide')) {
      return;
    }
    button.onPressed();
    await tester.pumpAndSettle();
  }

  Future<void> openNote(WidgetTester tester, String title) async {
    await space(tester, 'notes');
    await press(tester, 'page-show-list');
    await tap(tester, find.text(title).first);
    await keyboardDown(tester);
  }

  Future<void> shot(WidgetTester tester, String capture) async {
    // Pictures decode outside the frames a settle waits for.
    await Future<void>.delayed(const Duration(seconds: 2));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(tester.takeException(), isNull, reason: capture);
    if (!_computer) expect(key('kapy-talk'), findsNothing, reason: capture);
    if (_computer) {
      expect(
        tester.binding.renderViews.first.paintBounds.size,
        const Size(1280, 800) * tester.view.devicePixelRatio,
        reason: capture,
      );
    }
    await screenshot(_computer ? capture : '$_form-$capture', device: true);
  }

  void capture(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        await shot(tester, name);
      }, skip: _skip(name));

  capture('calendar', (tester) async {
    await open(tester);
    await space(tester, 'calendar');
    if (there(key('calendar-view-week'))) {
      await tap(tester, key('calendar-view-week'));
    }
    expect(find.text('Lunch with Priya'), findsOneWidget);
  });

  capture('tasks', (tester) async {
    await open(tester);
    await space(tester, 'tasks');
    expect(find.text('Do now'), findsOneWidget);
    expect(find.textContaining('1 of 6'), findsOneWidget);
  });

  capture('trip', (tester) async {
    // More's Hide week, so the sums fit under the to-dos.
    await open(tester, week: false);
    await openNote(tester, 'Lisbon trip');
    if (_short) {
      // Read down to the sums, past the title.
      tester
          .widget<NoteField>(find.byType(NoteField))
          .scrollController
          .jumpTo(_shortRead);
      await tester.pumpAndSettle();
    }
  });

  Future<void> voice(WidgetTester tester) async {
    await open(tester);
    await openNote(tester, 'Lisbon trip');
    await tap(
      tester,
      find.descendant(
        of: find.byType(NoteVoiceChip),
        matching: find.text(_tipsTitle),
      ),
    );
    expect(find.byType(VoiceNoteView), findsOneWidget);
    // The starters lead with posts for other apps by name; along to the ones
    // that are the app's own.
    if (there(key('voice-ask-starters'))) {
      await tester.drag(key('voice-ask-starters'), const Offset(-1500, 0));
      await tester.pumpAndSettle();
    }
  }

  capture('voice', (tester) async {
    await voice(tester);
    await tap(tester, find.text('Transcript'));
  });

  capture('voice-summary', voice);

  capture('meeting-note', (tester) async {
    await open(tester);
    await openNote(tester, 'Call with Arjun');
    expect(
      find.textContaining('Send the deck', findRichText: true),
      findsWidgets,
    );
  });

  capture('kapy-ai', (tester) async {
    await open(tester);
    // Kapy AI reads only meetings a calendar view has read.
    await space(tester, 'calendar');
    if (there(key('kapy-ask-bar'))) {
      await tap(tester, key('kapy-ask-bar'));
      await tap(tester, key('kapy-ask-chats'));
      await tap(tester, key('kapy-ai-chat-promise'));
    } else {
      await openNote(tester, 'Call with Arjun');
      await tap(tester, key('page-kapy-ai'));
    }
    await keyboardDown(tester);
    expect(
      find.textContaining('annual plan first', findRichText: true),
      findsWidgets,
    );
    if (_form == 'tab7') {
      // The narrow column follows the answer's end; read back to the question.
      await tester.drag(
        find.textContaining('Two things', findRichText: true).first,
        const Offset(0, 60),
      );
      await tester.pumpAndSettle();
    }
  });

  capture('diary', (tester) async {
    await open(tester);
    await openNote(tester, 'My day');
  });

  capture('month', (tester) async {
    await open(tester);
    await space(tester, 'calendar');
    await tap(tester, key('phone-calendar-month'));
  });

  capture('private', (tester) async {
    await open(tester, look: AppearanceMode.dark);
    await space(tester, 'notes');
    await tap(tester, key('kapy-ask-bar'));
    await tap(tester, key('kapy-ask-view'));
    // The filter pill is in view, and ensureVisible would scroll its row.
    await tester.tap(key('sidebar-notes-filter'));
    await tester.pumpAndSettle();
    await tap(tester, key('notes-filter-hidden'));
    await keyboardDown(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  capture('mac-meeting', (tester) async {
    await open(tester);
    await openNote(tester, 'Call with Arjun');
  });

  capture('mac-calendar', (tester) async {
    await open(tester);
    await space(tester, 'calendar');
    await tap(tester, key('calendar-view-week'));
    await press(tester, 'page-show-list');
  });
}
