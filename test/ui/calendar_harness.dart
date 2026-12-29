import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';
import 'package:kapy_notes/ui/calendar/calendar_sidebar.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart';
import 'package:kapy_notes/ui/calendar/calendar_when.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:kapy_notes/ui/page_pane.dart';
import 'package:kapy_notes/ui/context_menu.dart' show KapyMenuAction;
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/sidebar.dart' show SidebarWindowBar;
import 'package:kapy_notes/ui/tasks/task_sheet.dart' show TaskEditorBack;
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';

/// Thursday 10 December 2026, 10:40, as the boards draw it.
final calendarNow = DateTime(2026, 12, 10, 10, 40);
final calendarToday = DateTime(2026, 12, 10);

const monday24 = CalendarRegion(firstWeekday: DateTime.monday, use24Hour: true);
const sunday12 = CalendarRegion(
  firstWeekday: DateTime.sunday,
  use24Hour: false,
);

final workCalendar = calendar(
  googleAccount(),
  'work',
  'Work',
  color: const Color(0xFF6D88BE),
);
final teamCalendar = calendar(
  outlookAccount,
  'team',
  'Team',
  color: const Color(0xFF9C77B4),
);

CalendarEvent meeting(
  CalendarInfo calendar,
  String id,
  String title,
  DateTime start,
  Duration length, {
  bool allDay = false,
  Uri? videoLink,
  List<CalendarPerson> attendees = const [],
}) => CalendarEvent(
  kind: calendar.kind,
  accountId: calendar.accountId,
  calendarId: calendar.id,
  eventId: id,
  title: title,
  start: allDay ? start : start.toUtc(),
  end: allDay ? start.add(length) : start.add(length).toUtc(),
  allDay: allDay,
  videoLink: videoLink,
  attendees: attendees,
  response: CalendarResponse.accepted,
);

/// The boards' Thursday: Ana's birthday all day, Standup done, Pricing review
/// in 20 min on Meet, and two design reviews that overlap.
List<CalendarEvent> boardMeetings() => [
  meeting(
    workCalendar,
    'birthday',
    "Ana's birthday",
    DateTime.utc(2026, 12, 10),
    const Duration(days: 1),
    allDay: true,
  ),
  meeting(
    workCalendar,
    'standup',
    'Standup',
    DateTime(2026, 12, 10, 9, 30),
    const Duration(minutes: 15),
    videoLink: Uri.parse('https://meet.google.com/abc-defg-hij'),
  ),
  meeting(
    workCalendar,
    'pricing',
    'Pricing review with Arjun',
    DateTime(2026, 12, 10, 11),
    const Duration(minutes: 45),
    videoLink: Uri.parse('https://meet.google.com/xyz-abcd-efg'),
    attendees: const [
      CalendarPerson(name: 'Arjun Mehta'),
      CalendarPerson(name: 'Nadia Khan'),
      CalendarPerson(name: 'Sam', self: true),
    ],
  ),
  meeting(
    teamCalendar,
    'design',
    'Design review: Calendar',
    DateTime(2026, 12, 10, 14),
    const Duration(hours: 1),
  ),
  meeting(
    teamCalendar,
    'hiring',
    'Hiring panel',
    DateTime(2026, 12, 10, 14, 30),
    const Duration(minutes: 30),
  ),
];

/// A source with a Google and an Outlook account holding [events].
Future<CalendarSource> boardSource(
  WidgetTester tester, {
  List<CalendarEvent>? events,
  bool connected = true,
  LocalStore? store,
}) async {
  final keychain = MemorySecureStore();
  if (connected) {
    await tester.runAsync(
      () => connectAccounts(keychain, [googleAccount(), outlookAccount]),
    );
  }
  final all = events ?? boardMeetings();
  final source = fakeSource(
    keychain: keychain,
    store: store,
    now: () => calendarNow,
    providers: [
      testProvider(CalendarKind.google),
      testProvider(CalendarKind.outlook),
    ],
    readers: {
      googleAccount().key: FakeReader(
        [workCalendar],
        {
          'work': [
            for (final e in all)
              if (e.calendarId == 'work') e,
          ],
        },
      ),
      outlookAccount.key: FakeReader(
        [teamCalendar],
        {
          'team': [
            for (final e in all)
              if (e.calendarId == 'team') e,
          ],
        },
      ),
    },
  );
  addTearDown(source.dispose);
  return source;
}

/// The person's own things on the boards' Thursday: Standup notes with a
/// task open and one ticked today, a Call note from yesterday with Send the
/// deck at 12:00 and Book the train to plan, and Quote for the deck at
/// 16:00 with a reminder.
({CalendarAgenda agenda, FakeCalendarTimes times}) boardAgenda({
  FakeCalendarTimes? times,
}) {
  final standup = agendaNote(
    'standup',
    'Standup notes\nShip the calendar boards today\n☐ Review KAP-598',
    DateTime(2026, 12, 10, 9, 46),
  );
  final call = agendaNote(
    'call',
    'Call with Arjun\nPricing page by Friday',
    DateTime(2026, 12, 9, 15),
  );
  final quote = agendaNote(
    'quote',
    'Quote for the deck\n40 seats × 12 = 480 a month',
    DateTime(2026, 12, 10, 8),
  );
  final kept =
      times ??
      FakeCalendarTimes(
        tasks: {
          'Send the deck': (day: calendarToday, minute: 720, alert: false),
        },
        notes: {'quote': (day: calendarToday, minute: 960, alert: true)},
      );
  return (
    agenda: agendaOf(
      open: [
        agendaItem(standup, 'Review KAP-598'),
        agendaItem(call, 'Send the deck'),
        agendaItem(call, 'Book the train'),
      ],
      done: [
        agendaItem(
          standup,
          'Move the notes into the release page',
          doneAt: DateTime(2026, 12, 10, 9),
        ),
      ],
      notes: [standup, call, quote],
      times: kept,
    ),
    times: kept,
  );
}

/// What the calendar's actions were asked to do.
class ActionLog {
  final List<String> notes = [];
  final List<String> tasks = [];
  final List<DateTime> calendars = [];
  final List<(String, bool)> ticks = [];
  final List<CalendarEvent> meetingNotes = [];
  final List<CalendarWhenFor> whens = [];
  int connects = 0;

  /// While set, When stays open until it completes, as a person's would.
  Completer<void>? whenOpen;

  /// The tasks opened in the pane, in a sheet, and whose menus opened.
  final List<String> panes = [];
  final List<String> sheets = [];
  final List<String> menus = [];

  /// The tasks dropped on a day's All day, or on To plan with null.
  final List<(String, DateTime?)> onDays = [];

  CalendarActions get actions => CalendarActions(
    openNote: notes.add,
    openTask: tasks.add,
    openInCalendar: calendars.add,
    setDone: (task, done) => ticks.add((task.words, done)),
    connect: () => connects++,
    meetingNote: meetingNotes.add,
    when: (context, request, {anchor}) async {
      whens.add(request);
      await whenOpen?.future;
    },
    taskPane: (task, back) {
      panes.add(task.words);
      return HarnessTaskPane(task: task, back: back);
    },
    taskSheet: (context, task) => sheets.add(task.words),
    taskMenu: (context, task, at, {open}) => menus.add(task.words),
    taskOnDay: (context, task, day) => onDays.add((task.words, day)),
  );
}

/// A right-click on [finder]'s middle.
Future<void> rightClick(WidgetTester tester, Finder finder) async {
  final mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await mouse.addPointer(location: tester.getCenter(finder));
  await mouse.down(tester.getCenter(finder));
  await mouse.up();
  await mouse.removePointer();
  await tester.pumpAndSettle();
}

/// What stands in for the Tasks page's own editor in the Calendar's pane,
/// which needs the whole app: the task's words under its way back.
class HarnessTaskPane extends StatelessWidget {
  const HarnessTaskPane({super.key, required this.task, required this.back});

  final AgendaTask task;
  final TaskEditorBack back;

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('harness-task-pane'),
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      TextButton(
        key: const ValueKey('calendar-details-back'),
        onPressed: back.onBack,
        child: Text('‹ ${back.label}'),
      ),
      Text(task.words),
    ],
  );
}

/// Runs a test on a Mac, as Flutter and the app both see it.
final onMac = TargetPlatformVariant.only(TargetPlatform.macOS);
final onLinux = TargetPlatformVariant.only(TargetPlatform.linux);
final onIPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
final onAndroid = TargetPlatformVariant.only(TargetPlatform.android);
final onPhones = TargetPlatformVariant(const {
  TargetPlatform.iOS,
  TargetPlatform.android,
});

/// [child] in a 1440 by 900 window in [brightness], on the region given, on
/// the platform the test's variant sets.
Future<void> pumpCalendar(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.dark,
  CalendarRegion region = monday24,
  Size size = const Size(1440, 900),
}) async {
  AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
  CalendarRegion.debugOverride = region;
  addTearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    CalendarRegion.debugOverride = null;
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.dark
          ? KapyTheme.dark()
          : KapyTheme.light(),
      home: Builder(
        builder: (context) =>
            Material(color: context.palette.sidebarColor, child: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

CalendarMemory memoryAt(DateTime now) => CalendarMemory(now: () => now);

/// The Calendar page as the window lays it out: the sidebar, the title and
/// view controls, and the view.
Future<({CalendarMemory memory, ActionLog log, FakeCalendarTimes times})>
pumpCalendarPage(
  WidgetTester tester, {
  CalendarSource? source,
  ({CalendarAgenda agenda, FakeCalendarTimes times})? own,
  CalendarView view = CalendarView.day,
  DateTime? day,
  CalendarRegion region = monday24,
  Brightness brightness = Brightness.dark,
  DateTime Function()? now,
  Size size = const Size(1440, 900),
  bool sidebar = true,
}) async {
  final clock = now ?? () => calendarNow;
  final memory = CalendarMemory(now: clock);
  memory.showDay(day ?? calendarToday);
  memory.setView(view);
  final log = ActionLog();
  final (:agenda, :times) = own ?? boardAgenda();
  await pumpCalendar(
    tester,
    region: region,
    brightness: brightness,
    size: size,
    CalendarKeys(
      memory: memory,
      enabled: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sidebar)
            SizedBox(
              width: 260,
              child: CalendarSidebar(
                memory: memory,
                source: source,
                agenda: agenda,
                actions: log.actions,
                now: clock,
                windowBar: SidebarWindowBar(
                  title: 'Calendar',
                  count: agenda.toPlan(calendarToday).length,
                  noun: 'task',
                  countLabel: 'to plan',
                  onHide: () {},
                ),
              ),
            ),
          Expanded(
            child: PagePane(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Without the sidebar, the row is the narrow window's: the
                  // way to the list at its start, and More at its end.
                  PageToolbar(
                    crumb: CalendarPageTitle(memory: memory),
                    listVisible: sidebar,
                    onShowList: () {},
                    actions: [CalendarViewControls(memory: memory)],
                    actionsInMore: sidebar
                        ? null
                        : () => CalendarViewControls.linesInMore(memory),
                    moreActions: sidebar
                        ? const []
                        : const [
                            KapyMenuAction(
                              value: 'calendar-settings',
                              label: 'Calendar settings',
                            ),
                          ],
                    onMore: sidebar
                        ? null
                        : (value, _) =>
                              CalendarViewControls.chooseInMore(memory, value),
                  ),
                  Expanded(
                    child: CalendarPageBody(
                      memory: memory,
                      source: source,
                      agenda: agenda,
                      times: times,
                      actions: log.actions,
                      now: clock,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
  return (memory: memory, log: log, times: times);
}

/// The Calendar tab on a 393 by 852 phone, on the boards' Thursday.
Future<({CalendarMemory memory, ActionLog log})> pumpPhoneCalendar(
  WidgetTester tester, {
  CalendarSource? source,
  CalendarAgenda? agenda,
  DateTime? day,
  CalendarRegion region = monday24,
  Brightness brightness = Brightness.dark,
  DateTime Function()? now,
}) async {
  final clock = now ?? () => calendarNow;
  final memory = CalendarMemory(now: clock);
  if (day != null) memory.showDay(day);
  final log = ActionLog();
  await pumpCalendar(
    tester,
    region: region,
    brightness: brightness,
    size: const Size(393, 852),
    PhoneCalendar(
      memory: memory,
      source: source,
      agenda: agenda ?? boardAgenda().agenda,
      actions: log.actions,
      now: clock,
    ),
  );
  return (memory: memory, log: log);
}
