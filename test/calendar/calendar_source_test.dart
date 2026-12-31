import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/calendar/calendar_writer.dart';
import 'package:kapy_notes/calendar/change_events_in_build.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/system_questions.dart';

import 'calendar_fakes.dart';

void main() {
  final now = DateTime(2026, 12, 10, 9);
  final today = DateTime(2026, 12, 10);
  final tomorrow = DateTime(2026, 12, 11);

  final workCal = calendar(googleAccount(), 'work', 'Work', color: work);
  final holidays = calendar(
    googleAccount(),
    'holidays',
    'Holidays',
    shownByDefault: false,
  );
  final teamCal = calendar(outlookAccount, 'team', 'Team', color: team);

  late MemorySecureStore keychain;
  late FakeReader google;
  late FakeReader outlook;
  late FakeDeviceCalendar apple;

  setUp(() async {
    keychain = MemorySecureStore();
    await connectAccounts(keychain, [googleAccount(), outlookAccount]);
    keychain.reads = 0;
    google = FakeReader(
      [workCal, holidays],
      {
        'work': [
          event(workCal, 'standup', today.add(const Duration(hours: 10))),
          event(
            workCal,
            'declined',
            today.add(const Duration(hours: 11)),
            response: CalendarResponse.declined,
          ),
          event(
            workCal,
            'off',
            DateTime.utc(2026, 12, 10),
            length: const Duration(days: 1),
            allDay: true,
          ),
          event(
            workCal,
            'cancelled',
            today.add(const Duration(hours: 12)),
            cancelled: true,
          ),
        ],
        'holidays': [event(holidays, 'h', today.add(const Duration(hours: 1)))],
      },
    );
    outlook = FakeReader(
      [teamCal],
      {
        'team': [event(teamCal, 'review', today.add(const Duration(hours: 9)))],
      },
    );
    apple = FakeDeviceCalendar(access: PermissionState.allowed);
  });

  CalendarSource make({
    FakeSignIn? signIn,
    List<CalendarProvider> providers = const [],
    Map<String, CalendarWriter> writers = const {},
  }) => fakeSource(
    keychain: keychain,
    device: apple,
    readers: {googleAccount().key: google, outlookAccount.key: outlook},
    providers: providers,
    signIn: signIn,
    writers: writers,
    now: () => now,
  );

  test('nothing is read until something opens it', () {
    fakeAsync((async) {
      final source = make();
      async.elapse(const Duration(hours: 1));
      expect(keychain.reads, 0);
      expect(google.calendarReads, 0);
      expect(apple.watches, 0);
      expect(source.loaded, isFalse);
      source.dispose();
    });
  });

  test('opening reads accounts once, then calendars and events', () async {
    final source = make();
    source.open();
    await source.refresh();
    expect(keychain.reads, 1);
    expect(source.accounts, [googleAccount(), outlookAccount]);
    expect(source.calendarsOf(googleAccount()), [workCal, holidays]);
    expect(google.eventReads, 1, reason: 'Holidays is hidden, so not read');
    expect(outlook.eventReads, 1);
    expect(google.windows.single.start, DateTime(2026, 12, 3).toUtc());
    expect(google.windows.single.end, DateTime(2027, 1, 21).toUtc());
    source.close();
    source.dispose();
  });

  test('Settings reads calendars without events', () async {
    final source = make();
    source.open(events: false);
    await source.refresh();
    expect(google.calendarReads, greaterThan(0));
    expect(google.eventReads, 0);
    expect(apple.eventReads, 0);
    source.close(events: false);
    source.dispose();
  });

  test('every five minutes while open, never once closed', () {
    fakeAsync((async) {
      final source = make();
      source.open();
      source.open(events: false);
      async.flushMicrotasks();
      final first = google.calendarReads;
      async.elapse(const Duration(minutes: 5));
      expect(google.calendarReads, first + 1);
      source.close(events: false);
      async.elapse(const Duration(minutes: 5));
      expect(google.calendarReads, first + 2, reason: 'one opener is left');
      source.close();
      async.elapse(const Duration(minutes: 30));
      expect(google.calendarReads, first + 2);
      expect(apple.watches, 1);
      expect(apple.unwatches, 1);
      source.close();
      expect(apple.unwatches, 1, reason: 'an extra close does nothing');
      source.dispose();
    });
  });

  test('Calendar on the Mac saying it changed reads again, once settled', () {
    fakeAsync((async) {
      apple.list = [
        const CalendarInfo(
          kind: CalendarKind.apple,
          accountId: deviceAccountId,
          id: 'home',
          name: 'Home',
        ),
      ];
      final source = make();
      source.prefs.deviceCalendarsOn = true;
      source.open();
      async.flushMicrotasks();
      final before = apple.eventReads;
      apple.onChange!();
      apple.onChange!();
      async.elapse(const Duration(seconds: 1));
      expect(apple.eventReads, before + 1);
      source.close();
      expect(apple.onChange, isNull);
      source.dispose();
    });
  });

  test('the events shown leave out hidden calendars, cancelled ones, and '
      'what Show turns off', () async {
    final source = make();
    source.open();
    await source.refresh();
    List<String> ids() => [
      for (final e in source.eventsBetween(today, tomorrow)) e.eventId,
    ];
    expect(ids(), ['off', 'review', 'standup']);
    source.prefs.declinedMeetings = true;
    expect(ids(), ['off', 'review', 'standup', 'declined']);
    source.prefs.allDayEvents = false;
    expect(ids(), ['review', 'standup', 'declined']);
    source.setShown(teamCal, false);
    expect(ids(), ['standup', 'declined']);
    source.close();
    source.dispose();
  });

  group('an event in two calendars', () {
    CalendarEvent shared(
      CalendarInfo calendar,
      String id,
      String uid, {
      DateTime? at,
      String title = 'Pricing review',
    }) {
      final start = at ?? today.add(const Duration(hours: 14));
      return CalendarEvent(
        kind: calendar.kind,
        accountId: calendar.accountId,
        calendarId: calendar.id,
        eventId: id,
        title: title,
        start: start.toUtc(),
        end: start.add(const Duration(minutes: 30)).toUtc(),
        sharedId: uid,
      );
    }

    const home = CalendarInfo(
      kind: CalendarKind.apple,
      accountId: deviceAccountId,
      id: 'home',
      name: 'sam@rivera.studio',
    );
    const exchange = CalendarInfo(
      kind: CalendarKind.apple,
      accountId: deviceAccountId,
      id: 'exchange',
      name: 'Calendar',
      group: 'Exchange',
      exchange: true,
    );

    test("shows once, as the connected account's, until that calendar is "
        "hidden or removed, then as the device's", () async {
      google.byCalendar['work'] = [shared(workCal, 'g-pricing', 'p@google')];
      apple
        ..list = [home]
        ..all = [shared(home, 'A-pricing', 'P@google')];
      final source = make();
      await source.setDeviceCalendars(true);
      source.open();
      await source.refresh();
      List<String> pricing() => [
        for (final e in source.eventsBetween(today, tomorrow))
          if (e.title == 'Pricing review') e.key,
      ];
      final googleKey = 'google:g-1:work:g-pricing:';
      final appleKey = 'apple:$deviceAccountId:home:A-pricing:';
      expect(pricing(), [googleKey]);
      expect(
        source
            .eventsBetween(today, tomorrow)
            .firstWhere((e) => e.key == googleKey)
            .answersTo(appleKey),
        isTrue,
      );
      source.setShown(workCal, false);
      expect(pricing(), [appleKey]);
      source.setShown(workCal, true);
      await source.refresh();
      expect(pricing(), [googleKey]);
      source.setShown(home, false);
      expect(pricing(), [googleKey]);
      source.setShown(home, true);
      await source.refresh();
      await source.remove(googleAccount());
      expect(pricing(), [appleKey]);
      source.close();
      source.dispose();
    });

    test('is read once for the meeting reminder', () async {
      google.byCalendar['work'] = [shared(workCal, 'g-pricing', 'p@google')];
      apple
        ..list = [home]
        ..all = [shared(home, 'A-pricing', 'p@google')];
      final source = make();
      await source.setDeviceCalendars(true);
      final meetings = await source.readMeetings(
        today,
        today.add(const Duration(hours: 24)),
      );
      expect(
        [
          for (final m in meetings)
            if (m.title == 'Pricing review') m.kind,
        ],
        [CalendarKind.google],
      );
      source.dispose();
    });

    test('an Outlook account in Apple Calendar and connected here shows '
        'once, matched by title and time', () async {
      outlook.byCalendar['team'] = [
        shared(teamCal, 'O-pricing', 'graph-id'),
        shared(teamCal, 'O-retro', 'graph-retro', title: 'Retro'),
      ];
      apple
        ..list = [exchange, home]
        ..all = [
          shared(exchange, 'A-pricing', 'apple-id'),
          shared(home, 'A-other', 'apple-other'),
          shared(exchange, 'A-retro', 'apple-retro', title: 'Retro'),
        ];
      final source = make();
      await source.setDeviceCalendars(true);
      source.open();
      await source.refresh();
      List<String> titled(String title) => [
        for (final e in source.eventsBetween(today, tomorrow))
          if (e.title == title) e.key,
      ];
      expect(
        titled('Pricing review'),
        unorderedEquals([
          'outlook:o-1:team:O-pricing:',
          'apple:$deviceAccountId:home:A-other:',
        ]),
        reason: 'a calendar on the device that is not Exchange stays',
      );
      expect(titled('Retro'), ['outlook:o-1:team:O-retro:']);
      final meetings = await source.readMeetings(
        today,
        today.add(const Duration(hours: 24)),
      );
      expect(
        [
          for (final m in meetings)
            if (m.title == 'Pricing review' || m.title == 'Retro') m.key,
        ],
        unorderedEquals([
          'outlook:o-1:team:O-pricing:',
          'apple:$deviceAccountId:home:A-other:',
          'outlook:o-1:team:O-retro:',
        ]),
      );
      source.close();
      source.dispose();
    });

    test("a calendar on the device that isn't Exchange never pairs with "
        "the connected Outlook account's meeting", () async {
      outlook.byCalendar['team'] = [shared(teamCal, 'O-pricing', 'graph-id')];
      apple
        ..list = [exchange, home]
        ..all = [shared(home, 'A-other', 'apple-other')];
      final source = make();
      await source.setDeviceCalendars(true);
      source.open();
      await source.refresh();
      expect(
        [
          for (final e in source.eventsBetween(today, tomorrow))
            if (e.title == 'Pricing review') e.key,
        ],
        unorderedEquals([
          'outlook:o-1:team:O-pricing:',
          'apple:$deviceAccountId:home:A-other:',
        ]),
      );
      source.close();
      source.dispose();
    });

    test("an Exchange calendar named for another address isn't the "
        "connected Outlook account's", () async {
      final elsewhere = CalendarInfo(
        kind: CalendarKind.android,
        accountId: deviceAccountId,
        id: '7',
        name: 'Calendar',
        group: 'sam@other.org',
        exchange: true,
      );
      final mine = CalendarInfo(
        kind: CalendarKind.android,
        accountId: deviceAccountId,
        id: '8',
        name: 'Calendar',
        group: 'Sam@Acme.com',
        exchange: true,
      );
      final phone = FakeDeviceCalendar(
        access: PermissionState.allowed,
        kind: CalendarKind.android,
      );
      outlook.byCalendar['team'] = [shared(teamCal, 'O-pricing', 'graph')];
      phone
        ..list = [elsewhere]
        ..all = [shared(elsewhere, '12', 'phone')];
      final source = fakeSource(
        keychain: keychain,
        device: phone,
        readers: {googleAccount().key: google, outlookAccount.key: outlook},
        now: () => now,
      );
      await source.setDeviceCalendars(true);
      source.open();
      await source.refresh();
      int pricing() => source
          .eventsBetween(today, tomorrow)
          .where((e) => e.title == 'Pricing review')
          .length;
      expect(pricing(), 2);
      phone
        ..list = [mine]
        ..all = [shared(mine, '12', 'phone')];
      await source.refresh();
      expect(pricing(), 1);
      source.close();
      source.dispose();
    });
  });

  test('a watched range is kept current and widens the window', () async {
    final source = make();
    final view = source.watchRange(DateTime(2027, 3, 1), DateTime(2027, 3, 8));
    var changes = 0;
    view.addListener(() => changes++);
    source.open();
    await source.refresh();
    expect(google.windows.last.end, DateTime(2027, 3, 8).toUtc());
    expect(view.value, isEmpty);
    expect(changes, greaterThan(0));
    view.dispose();
    await source.refresh();
    expect(google.windows.last.end, DateTime(2027, 1, 21).toUtc());
    source.close();
    source.dispose();
  });

  test('an account that needs reconnecting keeps its show choices', () async {
    final source = make();
    source.open();
    await source.refresh();
    source.setShown(workCal, false);
    google.fail = const CalendarReadException(
      CalendarReadProblem.needsReconnecting,
    );
    await source.refresh();
    final account = source.accounts.first;
    expect(account.needsReconnecting, isTrue);
    expect(source.problemOf(account), CalendarReadProblem.needsReconnecting);
    expect(source.prefs.isShown(workCal), isFalse);
    expect(source.calendarsOf(account), [workCal, holidays]);
    source.close();
    source.dispose();
  });

  test(
    'a work account an admin blocks says so; offline keeps the events',
    () async {
      final source = make();
      source.open();
      await source.refresh();
      outlook.fail = const CalendarReadException(CalendarReadProblem.offline);
      await source.refresh();
      expect(source.problemOf(outlookAccount), CalendarReadProblem.offline);
      expect(
        source.eventsBetween(today, tomorrow).map((e) => e.eventId),
        contains('review'),
      );
      outlook.fail = const CalendarReadException(
        CalendarReadProblem.notAllowed,
      );
      await source.refresh();
      expect(source.problemOf(outlookAccount), CalendarReadProblem.notAllowed);
      source.close();
      source.dispose();
    },
  );

  test('removing an account deletes its tokens, revokes, and forgets its '
      'choices and events', () async {
    final signIn = FakeSignIn();
    final source = make(signIn: signIn);
    source.open();
    await source.refresh();
    source.setShown(holidays, true);
    await source.remove(googleAccount());
    expect(source.accounts, [outlookAccount]);
    expect(signIn.revoked, ['refresh-g-1']);
    expect(
      [for (final a in await CalendarTokenStore(keychain).read()) a.account],
      [outlookAccount],
    );
    expect(source.prefs.isShown(holidays), isFalse);
    expect(source.eventsBetween(today, tomorrow).map((e) => e.eventId), [
      'review',
    ]);
    source.close();
    source.dispose();
  });

  test(
    'connecting stores the tokens in the keychain and reads the account',
    () async {
      keychain = MemorySecureStore();
      final signIn = FakeSignIn(
        answer: (
          account: googleAccount(),
          tokens: CalendarTokens(
            accessToken: 'a',
            refreshToken: 'r',
            expiresAt: DateTime.utc(2100),
          ),
        ),
      );
      final source = make(
        signIn: signIn,
        providers: [testProvider(CalendarKind.google)],
      );
      source.open(events: false);
      await source.connect(CalendarKind.google);
      expect(source.accounts, [googleAccount()]);
      expect(source.connectProblem, isNull);
      final stored = (await CalendarTokenStore(keychain).read()).single;
      expect(stored.refreshToken, 'r');
      expect(source.calendarsOf(googleAccount()), [workCal, holidays]);
      await source.connect(CalendarKind.outlook);
      expect(source.accounts, hasLength(1), reason: 'Outlook isn\'t offered');
      source.close(events: false);
      source.dispose();
    },
  );

  group('Google Calendar and Outlook', () {
    ({CalendarAccount account, CalendarTokens tokens}) signedIn(
      CalendarAccount account,
    ) => (
      account: account,
      tokens: CalendarTokens(
        accessToken: 'a',
        refreshToken: 'fresh',
        expiresAt: DateTime.utc(2100),
      ),
    );

    List<CalendarProvider> both() => [
      testProvider(CalendarKind.google),
      testProvider(CalendarKind.outlook),
    ];

    test('a build with both client ids offers Google and Outlook, and '
        'connects a new Google account', () async {
      keychain = MemorySecureStore();
      final source = make(
        signIn: FakeSignIn(answer: signedIn(googleAccount())),
        providers: both(),
      );
      addTearDown(source.dispose);
      expect(
        [for (final p in source.providers) p.kind],
        [CalendarKind.google, CalendarKind.outlook],
      );
      source.open(events: false);
      await source.connect(CalendarKind.google);
      expect(source.connectProblem, isNull);
      expect(source.accounts, [googleAccount()]);
      expect(
        (await CalendarTokenStore(keychain).read()).single.refreshToken,
        'fresh',
      );
      source.close(events: false);
    });

    test('a Google account connected in an earlier build keeps reading after '
        'an update, and signs in again', () async {
      final source = make(
        signIn: FakeSignIn(answer: signedIn(googleAccount())),
        providers: both(),
      );
      addTearDown(source.dispose);
      source.open(events: false);
      await source.refresh();
      expect(source.calendarsOf(googleAccount()), [workCal, holidays]);
      await source.connect(CalendarKind.google);
      expect(source.connectProblem, isNull);
      expect(source.accounts.first, googleAccount());
      expect(source.accounts.first.needsReconnecting, isFalse);
      final stored = CalendarTokenStore(keychain);
      expect(
        (await stored.read())
            .firstWhere((a) => a.account == googleAccount())
            .refreshToken,
        'fresh',
      );
      source.close(events: false);
    });

    test('a build without a provider\'s client id leaves it out, and '
        'connects nothing of its kind', () async {
      keychain = MemorySecureStore();
      final source = make(
        signIn: FakeSignIn(answer: signedIn(googleAccount())),
        providers: [testProvider(CalendarKind.outlook)],
      );
      addTearDown(source.dispose);
      expect(
        [for (final p in source.providers) p.kind],
        [CalendarKind.outlook],
      );
      await source.connect(CalendarKind.google);
      expect(source.accounts, isEmpty);
      expect(source.connectProblem, isNull);
      expect(keychain.entries, isEmpty);
    });
  });

  test('a connect that fails says why; a cancelled one says nothing', () async {
    keychain = MemorySecureStore();
    final signIn = FakeSignIn(
      failure: const CalendarAuthException(CalendarAuthProblem.needsAdmin),
    );
    final source = make(
      signIn: signIn,
      providers: [testProvider(CalendarKind.outlook)],
    );
    await source.connect(CalendarKind.outlook);
    expect(source.connectProblem, CalendarAuthProblem.needsAdmin);
    expect(source.accounts, isEmpty);
    signIn.failure = const CalendarAuthException(CalendarAuthProblem.cancelled);
    await source.connect(CalendarKind.outlook);
    expect(source.connectProblem, isNull);
    expect(keychain.entries, isEmpty);
    source.dispose();
  });

  test('a device whose notes were removed forgets its accounts, what they '
      'showed and its choices, and reads none of them again', () async {
    final store = MemoryLocalStore();
    final source = fakeSource(
      keychain: keychain,
      store: store,
      device: apple,
      readers: {googleAccount().key: google, outlookAccount.key: outlook},
      now: () => now,
    );
    await source.setDeviceCalendars(true);
    source.prefs.meetingReminders = true;
    source.open();
    await source.refresh();
    expect(source.eventsBetween(today, tomorrow), isNotEmpty);
    final reads = (google.eventReads, outlook.eventReads, keychain.reads);
    var told = 0;
    source.prefs.addListener(() => told++);

    store.data.remove(CalendarPrefs.storeKey);
    keychain.entries.remove(CalendarTokenStore.entry);
    source.forgetAccounts();

    expect(told, 1, reason: 'the meeting reminders follow the switch off');
    expect(source.accounts, isEmpty);
    expect(source.calendarsOf(googleAccount()), isEmpty);
    expect(source.deviceCalendars, isEmpty);
    expect(source.eventsBetween(today, tomorrow), isEmpty);
    expect(source.prefs.meetingReminders, isFalse);
    expect(source.prefs.deviceCalendarsOn, isFalse);

    await source.refresh();
    expect(source.accounts, isEmpty);
    expect(source.eventsBetween(today, tomorrow), isEmpty);
    expect((google.eventReads, outlook.eventReads, keychain.reads), reads);
    source.close();
    source.dispose();
  });

  test('says its events are read only once a read with events has '
      'finished, and not after the accounts are forgotten', () async {
    final source = fakeSource(
      keychain: keychain,
      store: MemoryLocalStore(),
      device: apple,
      readers: {googleAccount().key: google, outlookAccount.key: outlook},
      now: () => now,
    );
    expect(source.eventsRead, isFalse);
    source.open(events: false);
    await source.refresh();
    expect(source.loaded, isTrue);
    expect(
      source.eventsRead,
      isFalse,
      reason: 'Settings lists calendars, not events',
    );
    source.close(events: false);

    source.open();
    await source.refresh();
    expect(source.eventsRead, isTrue);
    source.forgetAccounts();
    expect(source.eventsRead, isFalse);
    source.close();
    source.dispose();
  });

  test("events aren't read while an account's first read fails, and are "
      'once it reads; a later failure keeps them read', () async {
    final source = fakeSource(
      keychain: keychain,
      store: MemoryLocalStore(),
      device: apple,
      readers: {googleAccount().key: google, outlookAccount.key: outlook},
      now: () => now,
    );
    google.fail = const CalendarReadException(CalendarReadProblem.offline);
    source.open();
    await source.refresh();
    expect(source.eventsRead, isFalse);

    google.fail = null;
    await source.refresh();
    expect(source.eventsRead, isTrue);

    google.fail = const CalendarReadException(CalendarReadProblem.offline);
    await source.refresh();
    expect(source.eventsRead, isTrue);
    source.close();
    source.dispose();
  });

  test(
    'an account waiting to be reconnected leaves the events unread',
    () async {
      keychain = MemorySecureStore();
      await connectAccounts(keychain, [
        googleAccount(needsReconnecting: true),
        outlookAccount,
      ]);
      final source = fakeSource(
        keychain: keychain,
        store: MemoryLocalStore(),
        device: apple,
        readers: {googleAccount().key: google, outlookAccount.key: outlook},
        now: () => now,
      );
      source.open();
      await source.refresh();
      expect(source.accounts.first.needsReconnecting, isTrue);
      expect(google.calendarReads, 0, reason: 'it is not read at all');
      expect(source.eventsRead, isFalse);
      source.close();
      source.dispose();
    },
  );

  test('a token refreshed while the notes were being removed brings no '
      'account back', () async {
    final source = fakeSource(
      keychain: keychain,
      store: MemoryLocalStore(),
      device: apple,
      readers: {googleAccount().key: google, outlookAccount.key: outlook},
      now: () => now,
    );
    source.open();
    await source.refresh();
    expect(source.accounts, isNotEmpty);
    final held = keychain.entries[CalendarTokenStore.entry]!;

    keychain.entries.remove(CalendarTokenStore.entry);
    keychain.entries[CalendarTokenStore.entry] = held;
    source.forgetAccounts();
    await Future<void>.delayed(Duration.zero);

    expect(keychain.entries[CalendarTokenStore.entry], isNull);
    source.close();
    source.dispose();
  });

  test("the system's question for the device's calendars quiets the app's "
      'own notices, and a calendar already allowed asks nothing', () async {
    SystemQuestions.debugReset();
    addTearDown(SystemQuestions.debugReset);
    final allowed = make();
    await allowed.setDeviceCalendars(true);
    expect(apple.requests, 0);
    expect(SystemQuestions.recent, isFalse);

    apple = FakeDeviceCalendar();
    final source = make();
    await source.setDeviceCalendars(true);
    expect(apple.requests, 1);
    expect(SystemQuestions.recent, isTrue);
  });

  test('Apple Calendar asks macOS the first time, and stays off when '
      'refused', () async {
    apple = FakeDeviceCalendar(grant: false);
    final source = make();
    await source.setDeviceCalendars(true);
    expect(apple.requests, 1);
    expect(source.deviceAccess, PermissionState.denied);
    expect(source.prefs.deviceCalendarsOn, isFalse);

    apple = FakeDeviceCalendar();
    final granted = make();
    await granted.setDeviceCalendars(true);
    expect(granted.prefs.deviceCalendarsOn, isTrue);
    await granted.setDeviceCalendars(false);
    expect(granted.prefs.deviceCalendarsOn, isFalse);
    expect(apple.requests, 1);
    source.dispose();
    granted.dispose();
  });

  test('a calendar is connected with an account, or with Apple Calendar on '
      'and allowed', () async {
    final withAccounts = make();
    expect(await withAccounts.anyConnected(), isTrue);

    keychain = MemorySecureStore();
    final none = make();
    expect(await none.anyConnected(), isFalse);
    await none.setDeviceCalendars(true);
    expect(await none.anyConnected(), isTrue);
    await none.setDeviceCalendars(false);
    expect(await none.anyConnected(), isFalse);

    apple = FakeDeviceCalendar(grant: false);
    final refused = make();
    await refused.setDeviceCalendars(true);
    expect(await refused.anyConnected(), isFalse);
    withAccounts.dispose();
    none.dispose();
    refused.dispose();
  });

  group('changing events', () {
    final wider = CalendarTokens(
      accessToken: 'change-access',
      refreshToken: 'change-refresh',
      expiresAt: DateTime.utc(2100),
    );
    const device = CalendarAccount(
      kind: CalendarKind.apple,
      id: deviceAccountId,
      label: 'Apple Calendar',
    );
    late FakeSignIn signIn;
    late FakeWriter writer;

    setUp(() {
      changeEventsInBuild = true;
      signIn = FakeSignIn()..changeAnswer = wider;
      writer = FakeWriter();
    });
    tearDown(() => changeEventsInBuild = false);

    CalendarSource changing() => make(
      signIn: signIn,
      providers: [
        testProvider(CalendarKind.google),
        testProvider(CalendarKind.outlook),
      ],
      writers: {googleAccount().key: writer, device.key: writer},
    );

    CalendarEvent standupOf(CalendarSource source) => source
        .eventsBetween(today, tomorrow)
        .firstWhere((e) => e.eventId == 'standup');

    test(
      'a build without the switch asks for nothing and writes nothing',
      () async {
        changeEventsInBuild = false;
        final source = changing();
        addTearDown(source.dispose);
        source.open();
        await source.refresh();
        expect(source.changesEvents, isFalse);
        expect(source.canChange(googleAccount()), isFalse);
        expect(source.writerOf(googleAccount()), isNull);
        expect(
          await source.allowChanges(googleAccount()),
          CalendarAllowResult.stopped,
        );
        expect(signIn.changeAsked, isEmpty);
        final standup = standupOf(source);
        final result = await source.change(standup, CalendarChange.of(standup));
        expect(result.outcome, CalendarWriteOutcome.needsPermission);
        expect(writer.writes, isEmpty);
        source.close();
      },
    );

    test('the first change in an account signs in again for that account '
        'once, and its events keep being read', () async {
      final source = changing();
      addTearDown(source.dispose);
      source.open();
      await source.refresh();
      expect(source.canChange(googleAccount()), isFalse);

      final asking = source.allowChanges(googleAccount());
      expect(source.allowing, googleAccount().key);
      expect(await asking, CalendarAllowResult.allowed);
      expect(source.allowing, isNull);
      expect(signIn.changeAsked, [googleAccount()]);
      expect(signIn.revoked, isEmpty);
      expect(source.canChange(googleAccount()), isTrue);
      expect(source.canChange(outlookAccount), isFalse);
      final held = (await CalendarTokenStore(keychain).read()).first;
      expect(held.canChange, isTrue);
      expect(held.refreshToken, 'change-refresh');

      expect(
        await source.allowChanges(googleAccount()),
        CalendarAllowResult.allowed,
      );
      expect(signIn.changeAsked, hasLength(1));
      await source.refresh();
      expect(standupOf(source).title, 'Event standup');
      source.close();
    });

    test('a work account an admin must allow, no connection, or a sign-in '
        'left unfinished each leave the account reading only', () async {
      final source = changing();
      addTearDown(source.dispose);
      source.open();
      await source.refresh();
      for (final (problem, result) in [
        (CalendarAuthProblem.needsAdmin, CalendarAllowResult.needsAdmin),
        (CalendarAuthProblem.offline, CalendarAllowResult.offline),
        (CalendarAuthProblem.cancelled, CalendarAllowResult.stopped),
        (CalendarAuthProblem.missingAccess, CalendarAllowResult.stopped),
        (CalendarAuthProblem.failed, CalendarAllowResult.stopped),
      ]) {
        signIn.changeFailure = CalendarAuthException(problem);
        expect(await source.allowChanges(outlookAccount), result);
        expect(source.canChange(outlookAccount), isFalse);
        expect(source.accounts, contains(outlookAccount));
      }
      expect(
        (await CalendarTokenStore(keychain).read())
            .firstWhere((a) => a.account.key == outlookAccount.key)
            .canChange,
        isFalse,
      );
      source.close();
    });

    test("the device's own calendars ask the system once, and remember the "
        'answer', () async {
      apple.writeAccess = PermissionState.notAsked;
      final source = changing();
      addTearDown(source.dispose);
      expect(source.canChange(device), isFalse);
      expect(await source.allowChanges(device), CalendarAllowResult.allowed);
      expect(apple.writeRequests, 1);
      expect(source.canChange(device), isTrue);
      expect(source.prefs.changesAllowed(device.key), isTrue);
      expect(await source.allowChanges(device), CalendarAllowResult.allowed);
      expect(apple.writeRequests, 1);

      apple = FakeDeviceCalendar(access: PermissionState.allowed)
        ..writeAccess = PermissionState.notAsked
        ..grantWrite = false;
      final refused = changing();
      addTearDown(refused.dispose);
      expect(await refused.allowChanges(device), CalendarAllowResult.denied);
      expect(refused.canChange(device), isFalse);
      expect(refused.prefs.changesAllowed(device.key), isFalse);
      expect(signIn.changeAsked, isEmpty);
    });

    test('an Apple calendar with full access already changes events, '
        'asking nothing more', () async {
      final source = changing();
      addTearDown(source.dispose);
      expect(await source.allowChanges(device), CalendarAllowResult.allowed);
      expect(apple.writeRequests, 0);
    });

    test('a change is written once, over what was read, and shows at once; '
        'nothing is written before the account allows it', () async {
      final source = changing();
      addTearDown(source.dispose);
      source.open();
      await source.refresh();
      final standup = standupOf(source);
      final later = CalendarChange(
        title: standup.title,
        start: standup.start.add(const Duration(minutes: 45)),
        end: standup.end.add(const Duration(minutes: 45)),
      );
      expect(
        (await source.change(standup, later)).outcome,
        CalendarWriteOutcome.needsPermission,
      );
      expect(writer.writes, isEmpty);

      await source.allowChanges(googleAccount());
      final result = await source.change(standup, later);
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(writer.writes.single.$1, standup);
      expect(writer.writes.single.$2, later);
      final moved = standupOf(source);
      expect(moved.start, later.start);
      expect(moved.version, 'v2');
      source.close();
    });

    test('a change made elsewhere first shows the event as it is now, and '
        'nothing is tried again', () async {
      final source = changing();
      addTearDown(source.dispose);
      source.open();
      await source.refresh();
      await source.allowChanges(googleAccount());
      final standup = standupOf(source);
      final elsewhere = CalendarEvent(
        kind: standup.kind,
        accountId: standup.accountId,
        calendarId: standup.calendarId,
        eventId: standup.eventId,
        title: 'Standup, moved by Priya',
        start: standup.start.add(const Duration(hours: 2)),
        end: standup.end.add(const Duration(hours: 2)),
        version: 'v9',
      );
      writer.answer = CalendarWriteResult(
        CalendarWriteOutcome.changedElsewhere,
        event: elsewhere,
      );
      final result = await source.change(standup, CalendarChange.of(standup));
      expect(result.outcome, CalendarWriteOutcome.changedElsewhere);
      expect(writer.writes, hasLength(1));
      expect(standupOf(source).title, 'Standup, moved by Priya');

      writer.answer = CalendarWriteResult.noConnection;
      expect(
        (await source.delete(standupOf(source))).outcome,
        CalendarWriteOutcome.noConnection,
      );
      expect(writer.writes, hasLength(2));
      expect(standupOf(source).title, 'Standup, moved by Priya');
      source.close();
    });

    test('a delete takes the event out at once', () async {
      final source = changing();
      addTearDown(source.dispose);
      source.open();
      await source.refresh();
      await source.allowChanges(googleAccount());
      final standup = standupOf(source);
      final result = await source.delete(standup);
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(writer.writes.single, (standup, null));
      expect(
        source.eventsBetween(today, tomorrow).map((e) => e.eventId),
        isNot(contains('standup')),
      );
      source.close();
    });
  });

  test('the device calendars allowed to change are kept by digest, never by '
      'name', () {
    final store = MemoryLocalStore();
    final prefs = CalendarPrefs(store);
    expect(prefs.changesAllowed('apple:$deviceAccountId'), isFalse);
    prefs.allowChanges('apple:$deviceAccountId');
    prefs.allowChanges('apple:$deviceAccountId');
    expect(
      CalendarPrefs(store).changesAllowed('apple:$deviceAccountId'),
      isTrue,
    );
    expect(
      CalendarPrefs(store).changesAllowed('android:$deviceAccountId'),
      isFalse,
    );
    expect(store.data.toString(), isNot(contains(deviceAccountId)));
  });

  test('colours picked here win over the calendar\'s own', () {
    final prefs = CalendarPrefs(MemoryLocalStore());
    expect(prefs.colorOf(workCal), work);
    prefs.setColor(workCal, calendarColors[5]);
    expect(prefs.colorOf(workCal), calendarColors[5]);
    expect(prefs.colorOf(teamCal), team);
  });

  test('the preferences never name a calendar or an address', () {
    final store = MemoryLocalStore();
    final prefs = CalendarPrefs(store);
    final named = calendar(googleAccount(), 'sam@rivera.studio', 'Work');
    prefs.setShown(named, false);
    prefs.setColor(named, calendarColors.first);
    final written = store.data.toString();
    expect(written, isNot(contains('sam@')));
    expect(written, isNot(contains('rivera')));
    expect(written, isNot(contains('Work')));
    expect(prefs.isShown(named), isFalse);
  });
}
