import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_questions.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/notify/app_reminders.dart'
    show launchTap, launchTapSoon;
import 'package:kapy_notes/notify/day_check_in.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/focus_mode.dart';
import 'package:kapy_notes/ui/home_page.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart'
    show ReminderNotice;
import 'package:kapy_notes/ui/check_in/check_in_offer_row.dart';
import 'package:kapy_notes/ui/check_in/check_in_time.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:kapy_notes/ui/settings/settings_sections.dart';
import 'package:kapy_notes/ui/settings_rows.dart' show SettingsMetrics;
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore, openSettings, pressShortcut;
import 'support/back_forward.dart' show asDesktop;
import 'notify/fakes.dart' as fakes;

class _App {
  _App(
    this.store,
    this.notes,
    this.prefs,
    this.shortcuts,
    this.days,
    this.host,
    this.reminders,
  );

  final MemoryStore store;
  final NotesStore notes;
  final LayoutPrefs prefs;
  final ShortcutPrefs shortcuts;
  final NoteDayStore days;
  final fakes.FakeHost host;
  final ReminderScheduler reminders;
}

/// The notes' clock: noon today and on from there, so that no note's own time
/// reads as one the question is asked at, whatever the hour of the run.
DateTime _notesNow() => _noon.add(_sinceNoon.elapsed);
final _noon = DateTime.now().copyWith(
  hour: 12,
  minute: 0,
  second: 0,
  millisecond: 0,
  microsecond: 0,
);
final _sinceNoon = Stopwatch()..start();

/// The app over a fresh store with a scheduler on a fake system, as a first
/// run when [firstRun] says so. [tapped] is the payload of a notification
/// that started it, pressed with [tappedBy]: a phone reads it beside the
/// notes, and a desktop's `main()` before the app is built. With [held],
/// the system hasn't said yet. Into [seen] goes each note an editor showed,
/// in order, from the first frame on, and '' for the page with none.
Future<_App> _launch(
  WidgetTester tester, {
  bool firstRun = false,
  Size? size,
  MemoryStore? over,
  String? tapped,
  String? tappedBy,
  Completer<void>? held,
  List<String>? seen,
}) async {
  final store = over ?? MemoryStore();
  if (!firstRun && over == null) {
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
  }
  tester.view.physicalSize =
      size ??
      switch (AppPlatform.debugTargetPlatformOverride) {
        TargetPlatform.iOS || TargetPlatform.android => const Size(390, 844),
        _ => const Size(1200, 800),
      };
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final notes = NotesStore(store, now: _notesNow);
  final prefs = LayoutPrefs(store);
  final shortcuts = ShortcutPrefs(store);
  final days = NoteDayStore(store);
  final desktop = !AppPlatform.isMobile;
  if (tapped == null || desktop) {
    await notes.load();
    await days.load();
  }
  prefs.load();
  shortcuts.load();
  final host = fakes.FakeHost()
    ..launch = tapped
    ..launchedBy = tappedBy
    ..launchHeld = held;
  final checkIn = DayCheckIn(prefs: prefs.checkIn, notes: notes, days: days);
  final reminders = ReminderScheduler(
    host: host,
    store: fakes.MemoryStore(),
    read: () => checkIn.reminders,
    stale: () => checkIn.stale,
  );
  addTearDown(reminders.dispose);
  final read = tapped != null && desktop
      ? await launchTapSoon(launchTap(reminders, days))
      : null;
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      days: days,
      reminders: reminders,
      launchTap: read,
    ),
  );
  if (seen != null || tapped != null) {
    seen ??= [];
    for (var i = 0; i < 300; i++) {
      final shown = [
        for (final editor in tester.widgetList<NoteEditor>(
          find.byType(NoteEditor),
        ))
          editor.noteId,
        if (find.byType(HomePage).evaluate().isNotEmpty) '',
      ];
      if (shown.isNotEmpty && (seen.isEmpty || seen.last != shown.first)) {
        seen.add(shown.first);
      }
      if (!tester.binding.hasScheduledFrame &&
          find.byType(HomePage).evaluate().isNotEmpty) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 16));
    }
  }
  await tester.pumpAndSettle();
  return _App(store, notes, prefs, shortcuts, days, host, reminders);
}

Finder get _primary => find.byKey(const ValueKey('onboarding-primary'));
Finder get _notNow => find.byKey(const ValueKey('onboarding-not-now'));
Finder get _timeCard => find.byKey(const ValueKey('onboarding-check-in-time'));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Get started, Make it yours and Import's Not now: on to the question.
Future<void> _toCheckIn(WidgetTester tester) async {
  await _tap(tester, _primary);
  await _tap(tester, _primary);
  await _tap(tester, _notNow);
  expect(_timeCard, findsOneWidget);
}

String _question(DayCheckIn checkIn) => checkIn.reminders.first.title;

/// Runs the test as [platform], as far as the app is concerned.
void _on(TargetPlatform platform) {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
}

Finder get _offer => find.byKey(const ValueKey('check-in-offer'));

/// The payload of [day]'s question, today's when it doesn't say.
String _questionFor({DateTime? day}) {
  final question = checkInReminders(
    today: day ?? DateTime.now(),
    minute: 21 * 60,
    answered: false,
  ).first;
  return question.tap.payload(
    at: DateTime.now(),
    exact: true,
    actions: question.actions,
  );
}

/// What an earlier open left: Groceries last opened and, on a phone, the
/// list on screen.
Future<MemoryStore> _leftOnGroceries(WidgetTester tester) async {
  final app = await _launch(tester);
  final groceries = app.notes.create(body: 'Groceries\nOat milk');
  app.prefs.lastOpenedNoteId = groceries.id;
  app.prefs.phoneNoteOpen = false;
  await app.store.flush();
  await tester.pumpWidget(const SizedBox());
  return app.store;
}

/// The app opened again over what an earlier open left, as after a quit;
/// on a phone, back on Home's list unless [toList] says not.
Future<_App> _reopen(
  WidgetTester tester,
  _App app, {
  bool toList = true,
}) async {
  await tester.pumpWidget(const SizedBox());
  final again = await _launch(tester, over: app.store);
  final back = find.byKey(const ValueKey('note-back'));
  if (toList && back.evaluate().isNotEmpty) await _tap(tester, back);
  return again;
}

void main() {
  group('the first-run step', () {
    testWidgets('picks the time, then turns the question on and only then '
        'asks for notifications', (tester) async {
      final app = await _launch(tester, firstRun: true);
      await _toCheckIn(tester);
      expect(
        find.text(
          'Kapy Notes can ask once a day, at a time you choose. A few lines '
          'are enough, and they stay with that day.',
        ),
        findsOneWidget,
      );
      expect(find.text(checkInClock(21 * 60)), findsOneWidget);
      expect(app.host.asked, 0, reason: 'nothing asked before the yes');

      await _tap(tester, _timeCard);
      expect(find.text('Ask at'), findsWidgets);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('check-in-time-1320')),
        44,
        scrollable: find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Scrollable),
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('check-in-time-1320')));
      expect(app.prefs.checkIn.minute, 22 * 60);
      expect(app.prefs.checkIn.isOn, isFalse, reason: 'a time is not a yes');
      expect(find.text(checkInClock(22 * 60)), findsOneWidget);

      await _tap(tester, find.text('Ask me each day'));
      expect(app.prefs.checkIn.isOn, isTrue);
      expect(app.host.asked, 1);
      expect(find.text('You’re all set'), findsOneWidget);
    });

    testWidgets('Not now leaves it off and asks nothing', (tester) async {
      final app = await _launch(tester, firstRun: true);
      await _toCheckIn(tester);
      await _tap(tester, _notNow);
      expect(find.text('You’re all set'), findsOneWidget);
      expect(app.prefs.checkIn.isOn, isFalse);
      expect(app.host.asked, 0);
    });

    testWidgets('says nothing of a late alarm, on a phone that runs them '
        'late', (tester) async {
      _on(TargetPlatform.android);
      final app = await _launch(tester, firstRun: true);
      app.host.onTime = false;
      await app.reminders.refresh();
      await _toCheckIn(tester);
      expect(find.textContaining('may ask late'), findsNothing);
      await _tap(tester, find.text('Ask me each day'));
      expect(app.prefs.checkIn.isOn, isTrue);
      expect(find.textContaining('may ask late'), findsNothing);
      expect(find.textContaining('may come late'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('Settings › Notes', () {
    testWidgets('the switch turns it on and asks, then the time can change', (
      tester,
    ) async {
      final app = await _launch(tester);
      await openSettings(tester, section: SettingsSection.notes);
      expect(find.text('Each day'), findsOneWidget);
      expect(find.text('Ask at'), findsNothing, reason: 'off, no time row');

      await _tap(tester, find.text('Ask “How was your day?”'));
      expect(app.prefs.checkIn.isOn, isTrue);
      expect(app.host.asked, 1);
      expect(
        find.text('It stays quiet on days you’ve already written.'),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const ValueKey('check-in-time-button')));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('check-in-time-1230')),
        -44,
        scrollable: find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Scrollable),
        ),
      );
      await _tap(tester, find.byKey(const ValueKey('check-in-time-1230')));
      expect(app.prefs.checkIn.minute, 20 * 60 + 30);

      await _tap(tester, find.text('Ask “How was your day?”'));
      expect(app.prefs.checkIn.isOn, isFalse);
      expect(app.prefs.checkIn.minute, 20 * 60 + 30, reason: 'kept for later');
      expect(app.host.asked, 1, reason: 'asked once per install');
    });

    testWidgets('on an Android phone that runs alarms late, it says the '
        'question may come late, with the way to allow it on time', (
      tester,
    ) async {
      _on(TargetPlatform.android);
      final app = await _launch(tester, size: const Size(1200, 800));
      app.host.onTime = false;
      final late = find.textContaining('Kapy Notes may ask late on this ');
      await openSettings(tester, section: SettingsSection.notes);
      expect(late, findsNothing, reason: 'not while it is off');

      app.prefs.checkIn.isOn = true;
      await app.reminders.refresh();
      await tester.pumpAndSettle();
      expect(late, findsOneWidget);
      expect(find.textContaining('Reminders may come late'), findsNothing);
      await _tap(tester, find.text('Allow asking on time'));
      expect(app.host.allowedOnTime, 1);

      app.host.onTime = true;
      await app.reminders.refresh();
      await tester.pumpAndSettle();
      expect(late, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('on Linux, it says the app has to be running to ask', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final app = await _launch(tester);
      app.prefs.keepRunningInBackground = false;
      app.prefs.checkIn.isOn = true;
      await openSettings(tester, section: SettingsSection.notes);
      expect(
        find.text('Kapy Notes needs to be running on this computer to ask.'),
        findsOneWidget,
      );
      app.prefs.keepRunningInBackground = true;
      await tester.pumpAndSettle();
      expect(
        find.text('Kapy Notes needs to be running on this computer to ask.'),
        findsNothing,
      );
    });

    testWidgets('its notice box sits the notice gap under the footer, on a '
        'phone and beside a pointer', (tester) async {
      Future<void> check(TargetPlatform platform, double gap) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        final app = await _launch(tester, size: const Size(1200, 800));
        app.host.onTime = false;
        app.prefs.keepRunningInBackground = false;
        app.prefs.checkIn.isOn = true;
        await app.reminders.refresh();
        await openSettings(tester, section: SettingsSection.notes);
        final footer = tester.getRect(
          find.text('It stays quiet on days you’ve already written.'),
        );
        final box = tester.getRect(find.byType(ReminderNotice));
        expect(SettingsMetrics.noticeGap, gap);
        expect(box.top - footer.bottom, gap, reason: '$platform');
        await tester.pumpWidget(const SizedBox());
      }

      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await check(TargetPlatform.android, 16);
      await check(TargetPlatform.linux, 12);
    });

    testWidgets('on a Mac, it asks for the OK first, and after a no says how '
        'to turn notifications on', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final app = await _launch(tester);
      app.host.permitted = false;
      app.prefs.checkIn.isOn = true;
      await app.reminders.refresh();
      await openSettings(tester, section: SettingsSection.notes);
      expect(
        find.text('Kapy Notes needs your OK to ask on this Mac.'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Allow notifications'));
      expect(app.host.asked, 1);
      expect(
        find.text(
          'Notifications are off for Kapy Notes on this Mac, so it can’t ask.',
        ),
        findsOneWidget,
      );
      expect(find.text('Open System Settings'), findsOneWidget);
    });
  });

  group('the offer to somebody who had the app before', () {
    setUp(SystemQuestions.debugReset);
    tearDown(SystemQuestions.debugReset);

    testWidgets('Focus mode\'s tip never comes beside it', (tester) async {
      _on(TargetPlatform.macOS);
      var app = await _launch(tester);
      app.store.data['focusModeTipSessions.v1'] = 5;
      app.notes.create(body: 'Groceries\nOat milk');
      app = await _reopen(tester, app);
      if (!app.prefs.sidebarVisible) app.prefs.toggleSidebar();
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(NoteRow, 'Groceries'));
      expect(_offer, findsOneWidget);
      final tip = find.byType(FocusTip);
      Future<void> toggleList() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      }

      await toggleList();
      expect(app.prefs.sidebarVisible, isFalse);
      await tester.pump(const Duration(seconds: 70));
      await tester.pumpAndSettle();
      expect(tip, findsNothing);

      await toggleList();
      await _tap(tester, find.byKey(const ValueKey('check-in-offer-close')));
      await toggleList();
      expect(tip, findsOneWidget, reason: 'with the card gone, it may come');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('waits after one of the system\'s questions', (tester) async {
      _on(TargetPlatform.iOS);
      var app = await _launch(tester);
      await SystemQuestions.ask(() async {});
      app = await _reopen(tester, app);
      expect(_offer, findsNothing);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('comes on the open after the update, once, and goes for '
        'good with its ×', (tester) async {
      _on(TargetPlatform.iOS);
      var app = await _launch(tester);
      expect(_offer, findsNothing, reason: 'not on the open after the update');

      app = await _reopen(tester, app);
      expect(_offer, findsOneWidget);
      expect(find.text('How was your day?'), findsOneWidget);
      expect(find.text(checkInOfferLine), findsOneWidget);
      expect(find.text('Ask me each day'), findsOneWidget);
      expect(app.host.asked, 0, reason: 'nothing asked before the yes');

      await _tap(tester, find.byKey(const ValueKey('check-in-offer-close')));
      expect(_offer, findsNothing);
      expect(app.prefs.checkIn.isOn, isFalse);
      expect(app.host.asked, 0);

      app = await _reopen(tester, app);
      expect(_offer, findsNothing, reason: 'never again after either answer');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Ask me each day turns it on, asks for notifications, and '
        'says when it asks and where to change it', (tester) async {
      _on(TargetPlatform.iOS);
      var app = await _launch(tester);
      app = await _reopen(tester, app);
      expect(_offer, findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('check-in-offer-ask')));
      expect(app.prefs.checkIn.isOn, isTrue);
      expect(app.host.asked, 1);
      expect(_offer, findsNothing);
      expect(
        find.text(
          'Kapy Notes will ask each day at ${checkInClock(21 * 60)}. '
          'Change it in Settings › Notes.',
        ),
        findsOneWidget,
      );

      app.prefs.checkIn.isOn = false;
      app = await _reopen(tester, app);
      expect(_offer, findsNothing, reason: 'turned off later, not offered');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('after a no to notifications, the line says it can’t ask', (
      tester,
    ) async {
      _on(TargetPlatform.iOS);
      var app = await _launch(tester);
      app = await _reopen(tester, app);
      app.host.permitted = false;
      await _tap(tester, find.byKey(const ValueKey('check-in-offer-ask')));
      expect(app.prefs.checkIn.isOn, isTrue);
      expect(
        find.text(
          'Notifications are off for Kapy Notes, so it can’t ask. '
          'See Settings › Notes.',
        ),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('never comes to somebody the first-run step asked, whatever '
        'they said', (tester) async {
      _on(TargetPlatform.iOS);
      var app = await _launch(tester, firstRun: true);
      await _toCheckIn(tester);
      await _tap(tester, _notNow);
      expect(app.prefs.checkIn.offered, isTrue);
      app.store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      app.store.data[Onboarding.setupKey] = true;
      app = await _reopen(tester, app);
      expect(find.byKey(const ValueKey('onboarding-primary')), findsNothing);
      expect(app.prefs.checkIn.isOn, isFalse);
      expect(_offer, findsNothing);
      app = await _reopen(tester, app);
      expect(_offer, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('on a computer, it sits at the top of the list too', (
      tester,
    ) async {
      _on(TargetPlatform.macOS);
      var app = await _launch(tester);
      app = await _reopen(tester, app);
      expect(_offer, findsNothing, reason: 'it waits for the list');
      if (!app.prefs.sidebarVisible) app.prefs.toggleSidebar();
      await tester.pumpAndSettle();
      expect(_offer, findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('check-in-offer-ask')));
      expect(app.prefs.checkIn.isOn, isTrue);
      expect(app.host.asked, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('never where it is on already', (tester) async {
      _on(TargetPlatform.iOS);
      var app = await _launch(tester);
      app.prefs.checkIn.isOn = true;
      app = await _reopen(tester, app);
      expect(_offer, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('waits while a note is open over the list, and comes when '
        'the list is back', (tester) async {
      _on(TargetPlatform.iOS);
      var app = await _launch(tester);
      app.notes.create(body: 'Groceries\nOat milk');
      await tester.pumpAndSettle();
      app.prefs.lastOpenedNoteId = app.notes.notes.first.id;
      app.prefs.phoneNoteOpen = true;
      app = await _reopen(tester, app, toList: false);
      expect(find.byKey(const ValueKey('note-back')), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(_offer, findsNothing);
      await _tap(tester, find.byKey(const ValueKey('note-back')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(_offer, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('a start from a notification', () {
    testWidgets('on a phone left on the list, Write opens on a new entry for '
        'the day, with the cursor in it, never another note first', (
      tester,
    ) async {
      _on(TargetPlatform.iOS);
      final store = await _leftOnGroceries(tester);
      final seen = <String>[];
      final app = await _launch(
        tester,
        over: store,
        tapped: _questionFor(),
        tappedBy: 'write',
        seen: seen,
      );
      final entry = app.notes.notes.where(isDayEntry).single;
      expect(seen, [entry.id]);
      expect(app.prefs.lastOpenedNoteId, entry.id);
      expect(app.days.shownDayOf(entry.id), isNotNull);
      expect(FocusManager.instance.primaryFocus, isNotNull);
      expect(app.reminders.taps.pending, isNull, reason: 'opened once');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("last night's, tapped the next morning, opens on last night's "
        'entry', (tester) async {
      _on(TargetPlatform.android);
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1);
      final first = await _launch(tester);
      first.reminders.taps.offer(_questionFor(day: yesterday));
      await tester.pumpAndSettle();
      final entry = first.notes.notes.where(isDayEntry).single;
      first.notes.updateBody(entry.id, 'My day\nDinner with Meera.');
      final groceries = first.notes.create(body: 'Groceries\nOat milk');
      first.prefs.lastOpenedNoteId = groceries.id;
      await tester.pumpWidget(const SizedBox());

      final seen = <String>[];
      final app = await _launch(
        tester,
        over: first.store,
        tapped: _questionFor(day: yesterday),
        seen: seen,
      );
      expect(seen, [entry.id]);
      expect(app.notes.notes.where(isDayEntry), hasLength(1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('left unwritten, the entry it opened on goes as its tab '
        'closes, as one a tap opens does', (tester) async {
      _on(TargetPlatform.macOS);
      final first = await _launch(tester);
      final groceries = first.notes.create(body: 'Groceries\nOat milk');
      first.prefs.lastOpenedNoteId = groceries.id;
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());

      final app = await _launch(
        tester,
        over: first.store,
        tapped: _questionFor(),
      );
      final entry = app.notes.notes.where(isDayEntry).single;
      expect(app.prefs.lastOpenedNoteId, entry.id);
      await pressShortcut(
        tester,
        app.shortcuts.bindingFor(ShortcutAction.closeTab)!,
      );
      expect(app.notes.byId(entry.id), isNull, reason: 'nothing written');
      expect(app.notes.byId(groceries.id), isNotNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a note's reminder opens on its note, over the list and "
        'whatever was open', (tester) async {
      _on(TargetPlatform.iOS);
      final first = await _launch(tester);
      final dentist = first.notes.create(body: 'Dentist\nCall at nine');
      final groceries = first.notes.create(body: 'Groceries\nOat milk');
      first.prefs.lastOpenedNoteId = groceries.id;
      first.prefs.phoneNoteOpen = false;
      await tester.pumpWidget(const SizedBox());
      final tap = ReminderTap(
        ReminderKind.note,
        recordId: dentist.id,
        noteId: dentist.id,
      );
      final seen = <String>[];
      final app = await _launch(
        tester,
        over: first.store,
        tapped: tap.payload(at: DateTime.now(), exact: true),
        seen: seen,
      );
      expect(seen, [dentist.id]);
      expect(app.reminders.taps.pending, isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('when the system is slow to say, it starts as it always does, '
        'and opens the entry once it has said', (tester) async {
      _on(TargetPlatform.iOS);
      final first = await _launch(tester);
      final groceries = first.notes.create(body: 'Groceries\nOat milk');
      first.prefs.lastOpenedNoteId = groceries.id;
      await tester.pumpWidget(const SizedBox());
      final held = Completer<void>();
      final seen = <String>[];
      final app = await _launch(
        tester,
        over: first.store,
        tapped: _questionFor(),
        held: held,
        seen: seen,
      );
      expect(seen.where((id) => id.isNotEmpty), everyElement(groceries.id));
      expect(app.notes.notes.where(isDayEntry), isEmpty);

      held.complete();
      await tester.pumpAndSettle();
      final entry = app.notes.notes.where(isDayEntry).single;
      expect(app.prefs.lastOpenedNoteId, entry.id);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets('on a computer, the window opens on the entry, even with a '
          'note set to open on', (tester) async {
        _on(platform);
        final first = await _launch(tester);
        final groceries = first.notes.create(body: 'Groceries\nOat milk');
        first.prefs.defaultNoteId = groceries.id;
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());

        final seen = <String>[];
        final app = await _launch(
          tester,
          over: first.store,
          tapped: _questionFor(),
          tappedBy: 'write',
          seen: seen,
        );
        final entry = app.notes.notes.where(isDayEntry).single;
        expect(seen, [entry.id]);
        expect(app.prefs.defaultNoteId, groceries.id, reason: 'still theirs');
      }, variant: TargetPlatformVariant.only(platform));
    }
  });

  group('a tap on the question', () {
    String payloadFor(_App app, {DateTime? day}) {
      final question = checkInReminders(
        today: day ?? DateTime.now(),
        minute: 21 * 60,
        answered: false,
      ).first;
      return question.tap.payload(
        at: DateTime.now(),
        exact: true,
        actions: question.actions,
      );
    }

    testWidgets("last night's, tapped the next morning, opens last night's "
        "entry, not today's", (tester) async {
      _on(TargetPlatform.iOS);
      final app = await _launch(tester);
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1);

      app.reminders.taps.offer(payloadFor(app, day: yesterday), 'write');
      await tester.pumpAndSettle();
      final entry = app.notes.notes.where(isDayEntry).single;
      expect(app.days.shownDayOf(entry.id), yesterday);
      expect(app.prefs.lastOpenedNoteId, entry.id);
      app.notes.updateBody(entry.id, 'My day\nDinner with Meera.');
      await tester.pumpAndSettle();

      app.reminders.taps.offer(payloadFor(app, day: yesterday));
      await tester.pumpAndSettle();
      expect(app.notes.notes.where(isDayEntry), hasLength(1));
      expect(app.prefs.lastOpenedNoteId, entry.id, reason: 'the same one');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a note somebody names "My day" themselves is theirs: left '
        'with nothing under the name, it stays, and syncs as any note', (
      tester,
    ) async {
      asDesktop();
      final app = await _launch(tester);
      if (!app.prefs.sidebarVisible) app.prefs.toggleSidebar();
      final close = app.shortcuts.bindingFor(ShortcutAction.closeTab)!;
      await pressShortcut(
        tester,
        app.shortcuts.bindingFor(ShortcutAction.newNote)!,
      );
      final mine = app.notes.notes.firstWhere((n) => n.isBlank);
      app.notes.updateBody(mine.id, Note.dayEntryBody);
      await tester.pumpAndSettle();
      await pressShortcut(tester, close);
      final kept = app.notes.byId(mine.id);
      expect(kept, isNotNull, reason: 'their own words');
      expect(kept!.title, 'My day');
      expect(kept.isBlank, isFalse, reason: 'so sync sends it');
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets("on a phone, opens today's entry under its name with the "
        'cursor in it, and the same one the next time', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final app = await _launch(tester, size: const Size(390, 844));
      app.notes.create(body: 'Groceries\nOat milk');
      await tester.pumpAndSettle();
      final before = app.notes.notes.length;

      app.reminders.taps.offer(payloadFor(app), 'write');
      await tester.pumpAndSettle();
      expect(app.notes.notes, hasLength(before + 1));
      final entry = app.notes.notes.firstWhere(isDayEntry);
      expect(entry.body, Note.dayEntryBody);
      expect(entry.isHidden, isFalse);
      expect(app.days.shownDayOf(entry.id), isNotNull);
      final focused = FocusManager.instance.primaryFocus;
      expect(focused, isNotNull, reason: 'the cursor is in it');

      app.reminders.taps.offer(payloadFor(app));
      await tester.pumpAndSettle();
      expect(app.notes.notes, hasLength(before + 1), reason: 'the same one');
    });

    testWidgets(
      'on a computer, it opens in a tab of its own beside what was open, and '
      'goes as its tab closes with nothing written; written in, it stays',
      (tester) async {
        asDesktop();
        final app = await _launch(tester);
        if (!app.prefs.sidebarVisible) app.prefs.toggleSidebar();
        final groceries = app.notes.create(body: 'Groceries\nOat milk');
        await tester.pumpAndSettle();
        await _tap(tester, find.widgetWithText(NoteRow, 'Groceries').first);
        final close = app.shortcuts.bindingFor(ShortcutAction.closeTab)!;

        app.reminders.taps.offer(payloadFor(app));
        await tester.pumpAndSettle();
        final entry = app.notes.notes.firstWhere(isDayEntry);
        expect(app.prefs.lastOpenedNoteId, entry.id);
        await pressShortcut(tester, close);
        expect(app.notes.byId(entry.id), isNull, reason: 'nothing written');
        expect(app.notes.byId(groceries.id), isNotNull);

        app.reminders.taps.offer(payloadFor(app));
        await tester.pumpAndSettle();
        final next = app.notes.notes.firstWhere(isDayEntry);
        app.notes.updateBody(next.id, 'My day\nLong walk after work.');
        await tester.pumpAndSettle();
        await pressShortcut(tester, close);
        expect(app.notes.byId(next.id), isNotNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets("today's entry with words goes on, and the question is "
        'quiet once it has them', (tester) async {
      final app = await _launch(tester);
      app.prefs.checkIn.isOn = true;
      final written = app.notes.create(body: 'My day\nLong walk after work.');
      await tester.pumpAndSettle();
      final checkIn = DayCheckIn(
        prefs: app.prefs.checkIn,
        notes: app.notes,
        days: app.days,
      );
      expect(checkIn.answered, isTrue);
      expect(_question(checkIn), 'How was your day?');
      expect(checkIn.reminders.first.day.day, isNot(DateTime.now().day));

      app.reminders.taps.offer(payloadFor(app));
      await tester.pumpAndSettle();
      expect(app.notes.notes.where(isDayEntry).single.id, written.id);
    });
  });
}
