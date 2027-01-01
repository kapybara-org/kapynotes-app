import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/voice_player.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_times.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart' show AppFonts, KapyTheme;
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:kapy_notes/ui/editor/voice_chip.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/voice_note_ask.dart';
import 'package:kapy_notes/ui/voice_note_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_test.dart' show MemoryStore;
import 'audio/voice_player_test.dart' show FakeBackend;
import 'calendar/calendar_fakes.dart';
import 'fake_kapy_ai.dart';
import 'post_marks.dart';
import 'test_fonts.dart';

const train = 'Book the Sintra train tickets';
const cake = 'Order Ana’s cake';
const palace = 'Ask Ana which palace to see';
late DateTime _now;
late bool week;
late bool phone;
late LayoutPrefs prefs;
DateTime _clock = _now;
DateTime _taskClock = _now;

CalendarInfo get _work => calendar(
  googleAccount(),
  'work',
  'Work',
  color: Color(week ? 0xFFC9A447 : 0xFF4F7DC9),
);
CalendarInfo get _family => calendar(
  googleAccount(),
  'family',
  'Family',
  color: Color(week ? 0xFF9C77B4 : 0xFF9B6BAF),
);
CalendarInfo get _health => calendar(
  outlookAccount,
  'health',
  'Health',
  color: Color(week ? 0xFF3FA58C : 0xFF3F9B70),
);
CalendarInfo get _birthdays => calendar(
  outlookAccount,
  'birthdays',
  'Birthdays',
  color: Color(week ? 0xFFD45E86 : 0xFFA25E91),
);

CalendarEvent _ev(
  CalendarInfo cal,
  String id,
  String title,
  DateTime start,
  Duration length, {
  bool allDay = false,
  Uri? video,
  String? place,
}) => CalendarEvent(
  kind: cal.kind,
  accountId: cal.accountId,
  calendarId: cal.id,
  eventId: id,
  title: title,
  start: allDay ? start : start.toUtc(),
  end: allDay ? start.add(length) : start.add(length).toUtc(),
  allDay: allDay,
  videoLink: video,
  location: place,
  response: CalendarResponse.accepted,
);
List<CalendarEvent> homeEvents() {
  DateTime day(int day, int hour, [int minute = 0]) =>
      DateTime(2027, 1, day, hour, minute);
  const hour = Duration(hours: 1);
  const short = Duration(minutes: 15);
  return [
    for (final (i, word) in [
      'Walk',
      'Yoga',
      'School run',
      'Gym',
      'Morning walk',
    ].indexed)
      _ev(_work, 'walk$i', word, day(4 + i, 9, 30), short),
    _ev(
      _family,
      'dentist',
      'Dentist',
      day(6, 8, 45),
      const Duration(minutes: 30),
    ),
    _ev(_work, 'gym', 'Gym', day(6, 14), hour),
    _ev(
      _family,
      'ana',
      'Ana’s birthday',
      DateTime.utc(2027, 1, 8),
      const Duration(days: 1),
      allDay: true,
    ),
    _ev(_work, 'mum', 'Call Mum', day(8, 11), const Duration(minutes: 45)),
    _ev(_family, 'lunch', 'Lunch with Priya', day(8, 13), hour),
    _ev(_work, 'school', 'School pickup', day(8, 15), hour),
    _ev(_health, 'market', 'Farmers’ market', day(9, 9), hour),
    _ev(_birthdays, 'cinema', 'Cinema', day(9, 14, 30), hour),
    _ev(_friends, 'brunch', 'Brunch', day(10, 11), hour),
  ];
}

final _friends = calendar(
  googleAccount(),
  'friends',
  'Friends',
  color: const Color(0xFFC4953A),
);

List<CalendarEvent> _events() {
  const h1 = Duration(hours: 1);

  final meet = Uri.parse('https://meet.google.com/abc-defg-hij');
  DateTime d(int day, int h, [int m = 0]) => DateTime(2027, 1, day, h, m);
  return [
    _ev(_health, 'walk4', 'Morning walk', d(4, 8, 30), h1),
    _ev(_work, 'team4', 'Team meeting', d(4, 13), h1, video: meet),
    _ev(_health, 'yoga5', 'Yoga', d(5, 9), h1, place: 'Studio 2'),
    _ev(_family, 'pick5', 'School pickup', d(5, 15), h1),
    _ev(_health, 'dentist', 'Dentist', d(6, 8, 30), h1),
    _ev(_family, 'mum', 'Call Mum', d(6, 11), h1),
    _ev(
      _family,
      'priya',
      'Lunch with Priya',
      d(6, 13),
      const Duration(minutes: 90),
      place: 'Café Flora',
    ),
    _ev(_family, 'pick6', 'School pickup', d(6, 15), h1),
    _ev(_health, 'yoga7', 'Yoga', d(7, 9), h1, place: 'Studio 2'),
    _ev(_family, 'pick7', 'School pickup', d(7, 15), h1),
    _ev(
      _birthdays,
      'ana',
      'Ana’s birthday',
      DateTime.utc(2027, 1, 8),
      const Duration(days: 1),
      allDay: true,
    ),
    _ev(
      _health,
      'trip',
      'Trip planning with Ana',
      d(8, 10, 45),
      const Duration(minutes: 105),
      place: 'Home',
    ),
    _ev(_work, 'design', 'Design review', d(8, 14), h1, video: meet),
    _ev(
      _birthdays,
      'tea',
      'Birthday tea',
      d(8, 16),
      const Duration(minutes: 90),
      place: 'Ana’s place',
    ),
    _ev(
      _health,
      'market',
      'Farmers\u2019 market',
      d(9, 9, 30),
      const Duration(hours: 2),
      place: 'South Square',
    ),
    _ev(
      _family,
      'pottery',
      'Pottery class',
      d(9, 14),
      const Duration(minutes: 90),
      place: 'Studio 4',
    ),
    _ev(
      _family,
      'brunch',
      'Brunch with João',
      d(10, 11),
      const Duration(minutes: 90),
      place: 'Café Verde',
    ),
    _ev(
      _health,
      'river',
      'Walk by the river',
      d(10, 15, 30),
      const Duration(hours: 2),
      place: 'Boat house',
    ),
    _ev(
      _family,
      'lisbon',
      'Lisbon trip',
      DateTime.utc(2027, 1, 15),
      const Duration(days: 10),
      allDay: true,
    ),
  ];
}

Future<CalendarSource> _source(WidgetTester tester) async {
  final keychain = MemorySecureStore();
  await connectAccounts(keychain, [googleAccount(), outlookAccount]);
  final all = week ? _events() : homeEvents();
  List<CalendarEvent> of(CalendarInfo c) => [
    for (final e in all)
      if (e.calendarId == c.id) e,
  ];
  final source = fakeSource(
    keychain: keychain,
    now: () => _now,
    providers: [
      testProvider(CalendarKind.google),
      testProvider(CalendarKind.outlook),
    ],
    readers: {
      googleAccount().key: FakeReader(
        [_work, _family, _friends],
        {'friends': of(_friends), 'work': of(_work), 'family': of(_family)},
      ),
      outlookAccount.key: FakeReader(
        [_health, _birthdays],
        {'health': of(_health), 'birthdays': of(_birthdays)},
      ),
    },
  );
  addTearDown(source.dispose);
  return source;
}

late FakeKapyAi ai;
late NotesStore _notes;

Future<void> launch(WidgetTester tester, bool todo) async {
  PackageInfo.setMockInitialValues(
    appName: 'Kapy Notes',
    packageName: 'com.kapybara.kapynotes',
    version: '1.43.1',
    buildNumber: '1',
    buildSignature: '',
  );
  CalendarRegion.debugOverride = CalendarRegion(
    firstWeekday: DateTime.monday,
    use24Hour: true,
  );
  addTearDown(() => CalendarRegion.debugOverride = null);
  kapyAiAvailable = true;
  final store = MemoryStore();
  store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  store.data[Onboarding.setupKey] = true;
  store.data['rates.v1'] = RateSnapshot(
    base: 'USD',
    date: '05 Jan 2027',
    fetchedAt: DateTime(2027, 1, 5, 12),
    rates: const {'EUR': 0.861401},
  ).toJson();
  _clock = _now;
  _taskClock = _now;
  final notes = NotesStore(store, now: () => _clock);
  _notes = notes;
  prefs = LayoutPrefs(store);
  final tags = TagStore(store);
  await tags.load();
  final folders = FolderStore(store, now: () => _clock);
  await folders.load();
  final days = NoteDayStore(store, now: () => _clock);
  await days.load();
  final tasks = TaskLibrary(
    notes: notes,
    store: store,
    storage: MemoryDocStorage(),
    now: () => _taskClock,
  );
  await notes.load();
  await tasks.load();
  prefs.load();
  if (!week && !todo) prefs.sidebarWidth = 232;
  if (prefs.sidebarVisible == todo) prefs.toggleSidebar();

  Future<Note> add(DateTime at, String body) async {
    _clock = at;
    final n = notes.create(body: body);
    await tasks.reconcileNow();
    _taskClock = _taskClock.add(const Duration(seconds: 1));
    return n;
  }

  if (week) {
    final lisbon = await add(
      DateTime(2027, 1, 4, 18, 20),
      'Lisbon trip\n☐ Check our passport dates\n☐ Book the Sintra train tickets\n'
      '☐ Ask Ana which palace to see',
    );
    final birthdays = await add(
      DateTime(2027, 1, 5, 19),
      'Birthdays\n☐ Order Ana’s birthday cake\n☐ Wrap the gift',
    );
    final home = await add(
      DateTime(2027, 1, 6, 8, 5),
      'Home\n☐ Book the boiler service\n☐ Buy stamps\n☐ Return the library books',
    );
    final weekend = await add(
      DateTime(2027, 1, 6, 9, 40),
      'Weekend\n☐ Pack the picnic\n☐ Buy flowers',
    );
    _clock = _now;
    final travel = tags.create('Travel')!;
    tags.recolour(travel.id, 'slate');
    final family = tags.create('Family')!;
    tags.recolour(family.id, 'rose');
    final house = tags.create('House')!;
    tags.recolour(house.id, 'teal');
    final plans = tags.create('Plans')!;
    tags.recolour(plans.id, 'plum');
    tags.setTags(lisbon.id, [travel.id]);
    tags.setTags(birthdays.id, [family.id]);
    tags.setTags(home.id, [house.id]);
    tags.setTags(weekend.id, [plans.id]);
  } else {
    if (todo || phone) await add(_now, 'Ana’s birthday\n☐ $cake');
    if (todo) {
      await add(_now, 'Groceries\n☐ Pick up groceries');
      await add(_now, 'Home\n☐ Water the plants');
    }
    if (todo || !phone) {
      await add(
        _now,
        todo
            ? 'Lisbon trip\n☐ Book the flights\n☐ Pack our bags\n☐ $train'
            : 'Lisbon trip\n☐ $train',
      );
    }
    if (!todo && !phone) await add(_now, 'Weekend\n☐ Buy flowers');
    final control = TasksController(
      notes: notes,
      library: tasks,
      canEdit: (_) => true,
      now: () => _now,
    );
    TaskItem item(String words) =>
        control.openIn(null).firstWhere((i) => i.words == words);
    final today = DateTime(2027, 1, 8);
    if (todo) {
      control.setTime(
        item('Pick up groceries'),
        TaskTime(today, 990, alert: false),
      );
      await control.setDone(item('Book the flights'), done: true);
      control.setTime(item(train), TaskTime(today, 840, alert: true));
    } else if (!phone) {
      control.setTime(
        item('Buy flowers'),
        TaskTime(DateTime(2027, 1, 7), 720, alert: false),
      );
    }
    await tasks.reconcileNow();
    control.dispose();
  }
  await tester.pumpAndSettle();

  ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
  addTearDown(ai.dispose);
  final source = await _source(tester);

  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store)..loadCache(),
      prefs: prefs,
      shortcuts: ShortcutPrefs(store)..load(),
      tags: tags,
      folders: folders,
      days: days,
      tasks: tasks,
      kapyAi: ai,
      calendars: source,
    ),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pumpAndSettle();
  FocusManager.instance.primaryFocus?.unfocus();
  RegionTime.current.value = RegionTime(use24Hour: true);
  await tester.pumpAndSettle();
}

Future<void> _timeTasks(WidgetTester tester) async {
  final body = tester.widget<CalendarPageBody>(find.byType(CalendarPageBody));
  final all = [for (final n in _notes.notes) ...body.agenda.openTasksIn(n.id)];
  DateTime day(int d) => DateTime(2027, 1, d);
  final timed = <String, CalendarTime>{
    'Buy stamps': (day: day(6), minute: 16 * 60 + 30, alert: true),
    'Buy flowers': (day: day(7), minute: 12 * 60, alert: false),
  };
  for (final t in all) {
    if (timed[t.item.words] case final w?) body.times.setTask(t.item, w);
    if (t.item.words == 'Return the library books') {
      body.times.setTaskDay(t.item, day(6));
    }
  }
  await tester.pumpAndSettle();
}

Finder key(String name) => find.byKey(ValueKey(name));
late String film;
late Size size;
Future<void> shot(WidgetTester t, int i) async {
  final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
  await t.runAsync(() async {
    final frame = await layer.toImage(Offset.zero & (size * 2));
    final png = await frame.toByteData(format: ui.ImageByteFormat.png);
    frame.dispose();
    final file = File('${Platform.environment['FILMS']!}/$film/$i.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> voice(WidgetTester t) async {
  final ref = NoteVoiceRef(
    offset: 0,
    hash: 'shop',
    key: Uint8List(32),
    bytes: 2048,
    durationMs: 24000,
    peaks: Uint8List.fromList(
      List.generate(120, (i) => 30 + ((i * i * 13 + 7 * i) % 180)),
    ),
    transcript: VoiceTranscript(
      lang: 'en',
      engine: 'test',
      at: 1,
      segments: const [
        TranscriptSegment(
          s: 0,
          e: 6000,
          t: 'So today we finally opened the shop.',
        ),
        TranscriptSegment(
          s: 6000,
          e: 24000,
          t: 'It took three weeks. Mum was first through the door.',
        ),
      ],
    ),
  );
  final fake = FakeKapyAi(pro: true);
  addTearDown(fake.dispose);
  final player = VoicePlayer(files: (_) async => null, backend: FakeBackend());
  addTearDown(player.dispose);
  await t.pumpWidget(
    MaterialApp(
      theme: KapyTheme.light(),
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: phone ? 1.21 : 1,
        child: child!,
      ),
      home: Scaffold(
        body: VoiceNoteView(
          ref: ref,
          player: player,
          state: VoiceChipState.done,
          asSheet: phone,
          actions: VoiceNoteActions(
            ask: VoiceAskActions(
              kapyAi: fake,
              noteId: 'shop',
              hidden: false,
              onManageAccounts: () {},
              onSignIn: () {},
              onUpgrade: () async {},
            ),
            onInsert: (_) {},
            onChanged: (_) {},
            onRewrite: (_, {post}) async =>
                'It took three weeks, but we finally opened the shop today. Mum was first through the door.',
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  final make = key('voice-ask-make-post');
  expect(make.hitTestable(), findsOneWidget);
  await shot(t, 0);
  final touch = await t.startGesture(
    t.getCenter(make),
    kind: phone ? ui.PointerDeviceKind.touch : ui.PointerDeviceKind.mouse,
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 120));
  await shot(t, 30);
  await touch.up();
  await t.pumpAndSettle();
  await loadPostMarks(t, find.byType(VoiceNoteView));
  await t.pumpAndSettle();
  expect(key('post-networks'), findsOneWidget);
  await shot(t, 40);
}

Future<void> record(WidgetTester t) async {
  final todo = film.startsWith('todos');
  if (film.startsWith('voice')) return voice(t);
  await launch(t, todo);
  final page = todo ? 'tasks' : 'calendar';
  final tab = key('${phone ? 'bar' : 'rail'}-$page');
  if (phone && tab.evaluate().isEmpty) await tap(t, find.text('Back'));
  await tap(t, tab);
  if (week) {
    final boiler = find.text('Book the boiler service');
    if (boiler.evaluate().isNotEmpty) {
      final at = t.getRect(boiler.first);
      await t.tapAt(Offset(at.left - 18, at.center.dy));
      await t.pumpAndSettle();
    }
    await _timeTasks(t);
  }
  if (!todo && !phone) await t.sendKeyEvent(LogicalKeyboardKey.keyW);
  await t.pump(const Duration(seconds: 6));
  await t.pumpAndSettle();
  if (todo) {
    for (int i = 1; i <= 3; i++) {
      await tap(t, key('tasks-pair-left'));
    }
    expect(
      find.descendant(of: key('tasks-pair-right'), matching: find.text(train)),
      findsOneWidget,
    );
    await shot(t, 0);
    final at = t.getCenter(find.text('Pick').last);
    final g = await t.createGesture(
      kind: phone ? ui.PointerDeviceKind.touch : ui.PointerDeviceKind.mouse,
    );
    await g.addPointer(location: at);
    await g.moveTo(at);
    await t.pumpAndSettle();
    await shot(t, 30);
    await g.down(at);
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    await shot(t, 33);
    await g.up();
    await g.removePointer();
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pumpAndSettle();
    expect(find.text('Do now'), findsOneWidget);
    await shot(t, 34);
  } else if (phone) {
    await tap(t, key('phone-new'));
    expect(find.text('Add today at 14:00'), findsOneWidget);
    expect(find.text(train), findsNothing);
    await t.showKeyboard(key('when-title'));
    await shot(t, 0);
    for (int i = 1; i <= train.length; i++) {
      t.testTextInput.enterText(train.substring(0, i));
      await t.pump(const Duration(milliseconds: 50));
      await shot(t, 6 + i);
    }
    expect(find.text(train), findsOneWidget);
    final touch = await t.startGesture(t.getCenter(key('when-save')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await shot(t, 43);
    await touch.up();
    await t.pump();
    for (int i = 46; i <= 52; i++) {
      await t.pump(const Duration(milliseconds: 50));
      await shot(t, i);
    }
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    expect(key('when-sheet'), findsNothing);
    expect(find.text('14:00'), findsWidgets);
    await shot(t, 53);
  } else {
    final target = find.text(week ? palace : train).first;
    if (target.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(target);
      await t.pumpAndSettle();
    }
    final start = t.getCenter(target);
    final day = t.getRect(
      key('calendar-hours-${DateTime(2027, 1, 8).toIso8601String()}'),
    );
    final end = Offset(
      day.left + 10,
      day.top + (week ? 13.08 : 14.08) * day.height / 24,
    );
    expect((Offset.zero & size).contains(end), isTrue);
    await shot(t, 0);
    final g = await t.startGesture(start, kind: ui.PointerDeviceKind.mouse);
    await t.pump();
    for (int i = 19; i <= 56; i++) {
      await g.moveTo(
        Offset.lerp(start, end, Curves.easeInOut.transform((i - 18) / 38))!,
      );
      await t.pump(const Duration(milliseconds: 50));
      await shot(t, i);
    }
    await t.pumpAndSettle();
    await shot(t, 59);
    await g.up();
    await g.removePointer();
    await t.pumpAndSettle();
    await shot(t, 60);
    if (!week) {
      await t.tapAt(const Offset(132, 32));
      await t.pump();
      for (int i = 66; i <= 76; i++) {
        await t.pump(const Duration(milliseconds: 50));
        await shot(t, i);
      }
      await t.pumpAndSettle();
      expect(prefs.sidebarVisible, isFalse);
      await shot(t, 79);
    }
  }
  if (!todo) {
    final agenda = phone
        ? t.widget<PhoneCalendar>(find.byType(PhoneCalendar)).agenda
        : t.widget<CalendarPageBody>(find.byType(CalendarPageBody)).agenda;
    final tasks = [for (final n in _notes.notes) ...agenda.openTasksIn(n.id)];
    final scheduled = tasks.singleWhere(
      (task) => task.item.words == (week ? palace : train),
    );
    expect(scheduled.time?.day, DateTime(2027, 1, 8));
    expect(scheduled.time?.minute, week ? 780 : 840);
    if (week) {
      expect(key('calendar-task-${scheduled.id}'), findsOneWidget);
      expect(key('calendar-side-${scheduled.id}'), findsNothing);
    }
    if (phone) {
      expect(tasks.singleWhere((task) => task.item.words == cake).time, isNull);
      expect(find.text('Lunch with Priya'), findsOneWidget);
      expect(find.text('School pickup'), findsOneWidget);
    }
  }
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    final bytes = File(
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    ).readAsBytesSync();
    for (final family in AppFonts.uiFallback) {
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
    }
    AppPlatform.debugTargetPlatformOverride = null;
  });
  for (final name in [
    'todos-wide',
    'todos-phone',
    'calendar-wide',
    'calendar-phone',
    'week-wide',
    'voice-wide',
    'voice-phone',
  ]) {
    testWidgets(name, (t) async {
      film = name;
      week = name.startsWith('week');
      phone = name.endsWith('phone');
      _now = DateTime(
        2027,
        1,
        week ? 6 : 8,
        name == 'calendar-phone' ? 13 : 10,
        15,
      );
      final platform = phone ? TargetPlatform.iOS : TargetPlatform.macOS;
      debugDefaultTargetPlatformOverride = platform;
      AppPlatform.debugTargetPlatformOverride = platform;
      size = phone
          ? const Size(390, 844)
          : week
          ? const Size(1440, 900)
          : name.startsWith('voice')
          ? const Size(388, 640)
          : const Size(980, 620);
      t.view.physicalSize = size * 2;
      t.view.display.size = size * 2;
      t.view.devicePixelRatio = 2;
      if (phone && !name.startsWith('voice')) {
        t.view.padding = t.view.viewPadding = const FakeViewPadding(
          top: 94,
          bottom: 68,
        );
      }
      debugDisableShadows = false;
      try {
        await record(t);
      } finally {
        debugDisableShadows = true;
        debugDefaultTargetPlatformOverride = null;
        AppPlatform.debugTargetPlatformOverride = null;
        t.view.display.reset();
        t.view.reset();
      }
    });
  }
}
