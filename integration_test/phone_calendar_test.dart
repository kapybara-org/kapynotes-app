// Calendar on a phone, for a reviewer to hold against boards P01 to P05:
// the whole app over a source of fakes holding the boards' Thursday, so
// nothing reads the phone's own calendars or signs in anywhere.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_calendar_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The tab is taken dark on a Monday-first 24-hour region and light on a
// Sunday-first 12-hour one, as the boards draw them; then the month, a
// meeting's Details and To plan, dark. A second walk takes the first run,
// with this phone's own way to its calendars leading.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:material_ui/material_ui.dart';

import '../test/calendar/calendar_fakes.dart';
import '../test/support/store_updates.dart';
import '../test/ui/calendar_harness.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-calendar-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  tearDown(() => CalendarRegion.debugOverride = null);

  /// The app on the boards' Thursday at 10:40, over [calendars], with a
  /// note of the day holding a task.
  Future<LayoutPrefs> pumpApp(
    WidgetTester tester,
    CalendarSource calendars, {
    NoteDayStore? days,
  }) async {
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    final prefs = LayoutPrefs(store)..load();
    final notes = NotesStore(store, now: () => calendarNow);
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => calendarNow,
    );
    await notes.load();
    await library.load();
    notes.create(
      body: 'Standup notes\nShip the calendar boards today\n☐ Review KAP-598',
    );
    await library.reconcileNow();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tasks: library,
        days: days,
        calendars: calendars,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    return prefs;
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(ValueKey(name));

  /// Out of the note to the bar, and onto Calendar.
  Future<void> openCalendar(WidgetTester tester) async {
    if (key('note-back').evaluate().isNotEmpty) {
      await tap(tester, key('note-back'));
    }
    await tap(tester, key('bar-calendar'));
    expect(find.byType(PhoneCalendar), findsOneWidget);
  }

  testWidgets('the Calendar tab, its month, a meeting and To plan', (
    tester,
  ) async {
    CalendarRegion.debugOverride = monday24;
    final source = await boardSource(tester);
    final prefs = await pumpApp(tester, source);
    prefs.appearance = AppearanceMode.dark;
    await openCalendar(tester);
    expect(source.isOpen, isTrue);
    expect(find.text('Pricing review with Arjun'), findsOneWidget);
    expect(find.text('Review KAP-598'), findsOneWidget);
    await screenshot('calendar-tab-dark');

    await tap(tester, key('phone-calendar-month'));
    expect(key('phone-calendar-month-grid'), findsOneWidget);
    await screenshot('calendar-month-dark');
    await tap(tester, key('phone-calendar-day-2026-12-10'));
    expect(key('phone-calendar-month-grid'), findsNothing);

    await tap(tester, find.text('Pricing review with Arjun'));
    expect(key('phone-calendar-details'), findsOneWidget);
    expect(key('calendar-details-join'), findsOneWidget);
    await screenshot('calendar-details-dark');
    Navigator.of(tester.element(key('phone-calendar-details'))).pop();
    await tester.pumpAndSettle();

    // Notes, then Calendar again, so the tab is built anew on the
    // light board's region.
    CalendarRegion.debugOverride = sunday12;
    prefs.appearance = AppearanceMode.light;
    await tap(tester, key('bar-notes'));
    expect(source.isOpen, isFalse);
    await tap(tester, key('bar-calendar'));
    expect(find.text('11:00 AM–11:45 AM · Google Meet'), findsOneWidget);
    await screenshot('calendar-tab-light');
    expect(tester.takeException(), isNull);
  });

  testWidgets("a meeting's note: made from its Details, opened as the page "
      'with its line, and opened again from there', (tester) async {
    CalendarRegion.debugOverride = monday24;
    final source = await boardSource(tester);
    final days = NoteDayStore(_MemoryStore());
    final prefs = await pumpApp(tester, source, days: days);
    prefs.appearance = AppearanceMode.dark;
    await openCalendar(tester);
    await tap(tester, find.text('Pricing review with Arjun'));
    expect(find.text('Meeting note'), findsOneWidget);
    await tap(tester, key('calendar-details-meeting-note'));
    expect(key('phone-calendar-details'), findsNothing);
    expect(key('note-meeting-line'), findsOneWidget);
    expect(days.meetingNoteIds, hasLength(1));
    await screenshot('calendar-meeting-note-dark');

    await tap(tester, key('note-meeting-line'));
    expect(key('phone-calendar-details'), findsOneWidget);
    expect(find.text('Open note'), findsOneWidget);
    await screenshot('calendar-meeting-open-note-dark');
    Navigator.of(tester.element(key('phone-calendar-details'))).pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets("the first run leads with this phone's own calendars", (
    tester,
  ) async {
    CalendarRegion.debugOverride = monday24;
    final iPhone = Platform.isIOS;
    final device = FakeDeviceCalendar(
      kind: iPhone ? CalendarKind.apple : CalendarKind.android,
    );
    final source = fakeSource(
      keychain: MemorySecureStore(),
      device: device,
      providers: [
        if (iPhone) testProvider(CalendarKind.google),
        testProvider(CalendarKind.outlook),
      ],
      now: () => calendarNow,
    );
    addTearDown(source.dispose);
    final prefs = await pumpApp(tester, source);
    prefs.appearance = AppearanceMode.dark;
    await openCalendar(tester);
    expect(
      find.text(iPhone ? 'Use Apple Calendar' : "Use this phone's calendars"),
      findsOneWidget,
    );
    expect(
      key('calendar-intro-google'),
      findsNothing,
      reason: 'not until Google approves the app',
    );
    expect(key('calendar-intro-outlook'), findsOneWidget);
    await screenshot('calendar-first-run-dark');

    await tap(tester, key('calendar-intro-${device.kind.name}'));
    expect(device.requests, 1);
    expect(source.prefs.deviceCalendarsOn, isTrue);
    expect(tester.takeException(), isNull);
  });
}
