import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/core/keyring.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';
import 'package:kapy_notes/ui/calendars_pane.dart';
import 'package:kapy_notes/ui/reminders/reminder_scope.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/settings_rows.dart' show SettingsToggleRow;
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';
import '../notify/fakes.dart' show FakeHost, MemoryStore;

final _work = calendar(googleAccount(), 'work', 'Work', color: work);
final _team = calendar(outlookAccount, 'team', 'Team', color: team);
const _home = CalendarInfo(
  kind: CalendarKind.apple,
  accountId: appleAccountId,
  id: 'home',
  name: 'Home',
  color: Color(0xFF5FA071),
  group: 'iCloud',
);
const _holidays = CalendarInfo(
  kind: CalendarKind.apple,
  accountId: appleAccountId,
  id: 'holidays',
  name: 'Holidays in India',
  color: Color(0xFFC9A447),
  group: 'Other',
);

/// Runs on [platform], as Flutter and the app both see it.
TargetPlatformVariant _on(TargetPlatform platform) =>
    TargetPlatformVariant.only(platform);

void _follow() =>
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;

/// Settings opened on Calendars, over [source]. Returns the window's own
/// settings.
Future<LayoutPrefs> _open(
  WidgetTester tester,
  CalendarSource source, {
  Brightness brightness = Brightness.dark,
  ReminderScheduler? reminders,
  bool meetingStart = false,
  bool keepsRunning = true,
  bool remindsAtStart = true,
}) async {
  tester.view.physicalSize = const Size(1000, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = MemoryLocalStore();
  final layoutPrefs = LayoutPrefs(store)..load();
  if (meetingStart) layoutPrefs.meetingStartReminders = true;
  Widget scoped(Widget child) => reminders == null
      ? child
      : ReminderScope(
          reminders: reminders,
          syncOn: () => true,
          keepsRunning: () => keepsRunning,
          child: child,
        );
  await tester.pumpWidget(
    scoped(
      CalendarScope(
        source: source,
        remindsAtStart: remindsAtStart,
        child: MaterialApp(
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          home: Scaffold(
            body: SettingsDialog(
              layoutPrefs: layoutPrefs,
              shortcuts: ShortcutPrefs(store)..load(),
              rates: RatesRepository(store),
              notes: NotesStore(store),
              section: SettingsSection.calendars,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return layoutPrefs;
}

void main() {
  late MemorySecureStore keychain;
  late FakeAppleCalendar apple;
  late FakeSignIn signIn;

  setUp(() async {
    keychain = MemorySecureStore();
    apple = FakeAppleCalendar(access: PermissionState.allowed)
      ..list = [_home, _holidays];
    signIn = FakeSignIn();
    KeyringStatus.debugReset();
  });

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    KeyringStatus.debugReset();
  });

  CalendarSource make({
    List<CalendarProvider> providers = const [],
    bool withApple = true,
    FakeReader? google,
  }) {
    final source = fakeSource(
      keychain: keychain,
      apple: withApple ? apple : null,
      providers: providers,
      signIn: signIn,
      readers: {
        googleAccount().key: google ?? FakeReader([_work]),
        outlookAccount.key: FakeReader([_team]),
      },
    );
    addTearDown(source.dispose);
    return source;
  }

  for (final brightness in Brightness.values) {
    testWidgets('the Mac, ${brightness.name}: Apple Calendar, accounts, '
        'Show and Meeting notes', (tester) async {
      _follow();
      await connectAccounts(keychain, [googleAccount(), outlookAccount]);
      final source = make(
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
      );
      source.prefs.appleCalendar = true;
      await _open(tester, source, brightness: brightness);

      expect(
        find.byKey(const ValueKey('settings-section-calendars')),
        findsOneWidget,
      );
      for (final words in [
        'On this Mac',
        'Apple Calendar',
        'iCloud and the accounts in System Settings',
        'Home',
        'Holidays in India',
        'Accounts',
        'sam@rivera.studio',
        'sam@acme.com',
        'Work',
        'Team',
        'Add an account',
        'Show',
        'All-day events',
        'Meetings you declined',
        'Meeting notes',
        'Put the time and people in the note',
        'Link earlier notes with the same people',
        'Kapy Notes only reads your calendars and never changes them.',
      ]) {
        expect(find.text(words), findsWidgets, reason: words);
      }
      expect(find.text('iCloud'), findsOneWidget, reason: 'two groups');
      expect(find.text('Google Calendar'), findsNWidgets(2));
      expect(find.text('Outlook'), findsNWidgets(2));
      expect(find.text('Remove'), findsNWidgets(2));
      expect(find.text(KeyringNotice.connect), findsNothing);
      expect(
        find.text('Remind me to take notes when a meeting starts'),
        findsOneWidget,
      );
    }, variant: _on(TargetPlatform.macOS));
  }

  testWidgets('no client ids: no way to add an account, and no Accounts', (
    tester,
  ) async {
    _follow();
    final source = make();
    await _open(tester, source);
    expect(find.text('Accounts'), findsNothing);
    expect(find.byKey(const ValueKey('calendars-accounts')), findsNothing);
    expect(find.text('Show'), findsOneWidget);
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('Linux: no Mac group, and the keyring notice when there\'s no '
      'keyring', (tester) async {
    _follow();
    KeyringStatus.debugReset(available: false);
    final source = make(
      withApple: false,
      providers: [testProvider(CalendarKind.google)],
    );
    await _open(tester, source);
    expect(find.text('On this Mac'), findsNothing);
    expect(find.text(KeyringNotice.connect), findsOneWidget);
    expect(
      find.byKey(const ValueKey('calendars-connect-google')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('calendars-connect-outlook')),
      findsNothing,
    );
  }, variant: _on(TargetPlatform.linux));

  testWidgets('turning Apple Calendar on asks macOS; refused, it points to '
      'System Settings', (tester) async {
    _follow();
    apple = FakeAppleCalendar(grant: false)..list = [_home];
    final source = make();
    await _open(tester, source);
    expect(find.text('Home'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('calendars-apple')));
    await tester.pumpAndSettle();
    expect(apple.requests, 1);
    expect(source.prefs.appleCalendar, isFalse);
    expect(
      find.text("Kapy Notes isn't allowed to see your calendars."),
      findsOneWidget,
    );
    expect(find.text('Open System Settings'), findsOneWidget);
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('turning Apple Calendar on lists the Mac\'s calendars', (
    tester,
  ) async {
    _follow();
    apple = FakeAppleCalendar()..list = [_home];
    final source = make();
    await _open(tester, source);
    await tester.tap(find.byKey(const ValueKey('calendars-apple')));
    await tester.pumpAndSettle();
    expect(source.prefs.appleCalendar, isTrue);
    expect(find.text('Home'), findsOneWidget);
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('a calendar\'s box shows or hides it, and its colour can be '
      'picked', (tester) async {
    _follow();
    await connectAccounts(keychain, [googleAccount()]);
    final source = make();
    await _open(tester, source);
    final row = find.byKey(ValueKey('calendars-calendar-${_work.key}'));
    await tester.tap(find.descendant(of: row, matching: find.text('Work')));
    await tester.pumpAndSettle();
    expect(source.prefs.isShown(_work), isFalse);
    expect(
      tester.getSemantics(row),
      isSemantics(hasCheckedState: true, isChecked: false, label: 'Work'),
    );

    await tester.tap(find.bySemanticsLabel('Colour for Work'));
    await tester.pumpAndSettle();
    final green = calendarColors[5];
    await tester.tap(
      find.byKey(ValueKey('calendars-color-${green.toARGB32()}')),
    );
    await tester.pumpAndSettle();
    expect(source.prefs.colorOf(_work), green);
    expect(source.prefs.isShown(_work), isFalse);
    expect(
      find.byKey(ValueKey('calendars-color-${green.toARGB32()}')),
      findsNothing,
    );
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('Remove takes the account and its calendars away', (
    tester,
  ) async {
    _follow();
    await connectAccounts(keychain, [googleAccount(), outlookAccount]);
    final source = make();
    await _open(tester, source);
    await tester.tap(
      find.byKey(ValueKey('calendars-remove-${googleAccount().key}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('sam@rivera.studio'), findsNothing);
    expect(find.text('Work'), findsNothing);
    expect(find.text('sam@acme.com'), findsOneWidget);
    expect(signIn.revoked, ['refresh-g-1']);
    expect(
      [for (final a in await CalendarTokenStore(keychain).read()) a.account],
      [outlookAccount],
    );
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('an account that needs reconnecting says so and offers it', (
    tester,
  ) async {
    _follow();
    await connectAccounts(keychain, [googleAccount(needsReconnecting: true)]);
    signIn.answer = (
      account: googleAccount(),
      tokens: CalendarTokens(
        accessToken: 'a',
        refreshToken: 'fresh',
        expiresAt: DateTime.utc(2100),
      ),
    );
    final source = make(
      withApple: false,
      providers: [testProvider(CalendarKind.google)],
    );
    await _open(tester, source);
    expect(find.text('sam@rivera.studio · Signed out'), findsOneWidget);
    await tester.tap(
      find.byKey(ValueKey('calendars-reconnect-${googleAccount().key}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('sam@rivera.studio'), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);
    expect(source.accounts.single.needsReconnecting, isFalse);
  }, variant: _on(TargetPlatform.windows));

  testWidgets('connecting waits on the browser, can be cancelled, and says '
      'why one failed', (tester) async {
    _follow();
    final source = make(
      withApple: false,
      providers: [testProvider(CalendarKind.outlook)],
    );
    signIn.hold = Completer<void>();
    signIn.failure = const CalendarAuthException(CalendarAuthProblem.cancelled);
    await _open(tester, source);
    await tester.tap(find.byKey(const ValueKey('calendars-connect-outlook')));
    await tester.pump();
    expect(
      find.text('Finish connecting Outlook in your browser'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('calendars-connect-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Add an account'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('calendars-connect-problem')),
      findsNothing,
    );

    signIn.failure = const CalendarAuthException(
      CalendarAuthProblem.needsAdmin,
    );
    await tester.tap(find.byKey(const ValueKey('calendars-connect-outlook')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Your work account needs your IT admin to allow Kapy Notes first.',
      ),
      findsOneWidget,
    );
  }, variant: _on(TargetPlatform.windows));

  testWidgets('Show and Meeting notes switch and stay on this device', (
    tester,
  ) async {
    _follow();
    final store = MemoryLocalStore();
    final source = fakeSource(keychain: keychain, store: store);
    addTearDown(source.dispose);
    await _open(tester, source);
    for (final key in [
      'calendars-all-day',
      'calendars-declined',
      'calendars-meeting-details',
      'calendars-link-earlier',
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    final prefs = CalendarPrefs(store);
    expect(prefs.allDayEvents, isFalse);
    expect(prefs.declinedMeetings, isTrue);
    expect(prefs.meetingDetails, isFalse);
    expect(prefs.linkEarlierNotes, isFalse);
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('Remind me to take notes when a meeting starts is the last '
      'Meeting notes row, off until turned on, and kept for this window', (
    tester,
  ) async {
    _follow();
    final layoutPrefs = await _open(tester, make());
    final row = find.byKey(const ValueKey('calendars-meeting-start'));
    expect(
      find.descendant(
        of: row,
        matching: find.text('Remind me to take notes when a meeting starts'),
      ),
      findsOneWidget,
    );
    expect(
      tester.getRect(row).top,
      greaterThan(
        tester
            .getRect(find.byKey(const ValueKey('calendars-link-earlier')))
            .top,
      ),
    );
    bool shown() => tester.widget<SettingsToggleRow>(row).value;
    expect(layoutPrefs.meetingStartReminders, isFalse);
    expect(shown(), isFalse);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(layoutPrefs.meetingStartReminders, isTrue);
    expect(shown(), isTrue);
    layoutPrefs.meetingStartReminders = false;
    await tester.pumpAndSettle();
    expect(shown(), isFalse, reason: 'follows the switch wherever it moves');
    expect(
      calendarSearchEntries(
        make(),
        layoutPrefs,
        remindsAtStart: true,
      ).singleWhere((e) => e.target == 'calendars-meeting-start').value,
      'Off',
    );
  }, variant: _on(TargetPlatform.macOS));

  group('turning the meeting-start reminder on', () {
    late FakeHost host;
    late ReminderScheduler reminders;

    setUp(() {
      host = FakeHost();
      reminders = ReminderScheduler(
        host: host,
        store: MemoryStore(),
        read: () => const [],
      );
      addTearDown(reminders.dispose);
    });

    Finder row() => find.byKey(const ValueKey('calendars-meeting-start'));

    testWidgets('asks for permission the first time, as the person\'s own '
        'action, and never again', (tester) async {
      _follow();
      final layoutPrefs = await _open(tester, make(), reminders: reminders);
      expect(host.asked, 0, reason: 'opening Settings asks nothing');
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(layoutPrefs.meetingStartReminders, isTrue);
      expect(host.asked, 1);
      expect(reminders.hasAsked, isTrue);
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(host.asked, 1, reason: 'turning it off asks nothing');
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(host.asked, 1, reason: 'asked once per install');
    }, variant: _on(TargetPlatform.macOS));

    Finder cantRemind() =>
        find.byKey(const ValueKey('calendars-meeting-start-cant-remind'));

    testWidgets('on while notifications are off, it says so under the row, '
        'with the way to turn them on', (tester) async {
      _follow();
      await reminders.askPermission();
      reminders.canNotify.value = false;
      final layoutPrefs = await _open(
        tester,
        make(),
        reminders: reminders,
        meetingStart: true,
      );
      expect(cantRemind(), findsOneWidget);
      expect(
        find.descendant(
          of: cantRemind(),
          matching: find.text(
            'Notifications are off for Kapy Notes on this Mac, so it won’t '
            'show this reminder.',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Open System Settings'), findsOneWidget);
      expect(
        tester.getRect(cantRemind()).top,
        greaterThanOrEqualTo(tester.getRect(row()).bottom),
      );
      layoutPrefs.meetingStartReminders = false;
      await tester.pumpAndSettle();
      expect(cantRemind(), findsNothing, reason: 'off says nothing');
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('on while this Mac can remind, nothing is said', (
      tester,
    ) async {
      _follow();
      await reminders.askPermission();
      await _open(tester, make(), reminders: reminders, meetingStart: true);
      expect(cantRemind(), findsNothing);
      reminders.canNotify.value = false;
      await tester.pumpAndSettle();
      expect(cantRemind(), findsOneWidget, reason: 'turned off later');
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('Linux, not kept running: it needs to be running, and Keep '
        'running… shows that switch in General', (tester) async {
      _follow();
      await _open(
        tester,
        make(),
        reminders: reminders,
        meetingStart: true,
        keepsRunning: false,
      );
      expect(
        find.text(
          'Kapy Notes needs to be running on this computer to remind you.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep running…'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendars-pane')), findsNothing);
      expect(find.byKey(const ValueKey('keep-running-toggle')), findsOneWidget);
    }, variant: _on(TargetPlatform.linux));

    testWidgets('a build that reminds at no meeting start offers no switch, '
        'no line and no search entry, even with it left on', (tester) async {
      _follow();
      reminders.canNotify.value = false;
      final layoutPrefs = await _open(
        tester,
        make(),
        reminders: reminders,
        meetingStart: true,
        remindsAtStart: false,
      );
      expect(row(), findsNothing);
      expect(cantRemind(), findsNothing);
      expect(
        find.byKey(const ValueKey('calendars-link-earlier')),
        findsOneWidget,
        reason: 'the rest of Meeting notes stays',
      );
      expect(
        calendarSearchEntries(
          make(),
          layoutPrefs,
          remindsAtStart: false,
        ).where((e) => e.target == 'calendars-meeting-start'),
        isEmpty,
      );
      expect(host.asked, 0);
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('already on, Settings asks nothing', (tester) async {
      _follow();
      await _open(tester, make(), reminders: reminders, meetingStart: true);
      expect(host.asked, 0);
      expect(reminders.hasAsked, isFalse);
    }, variant: _on(TargetPlatform.macOS));
  });

  testWidgets('every search entry lands on a row in the pane', (tester) async {
    _follow();
    final source = make(providers: [testProvider(CalendarKind.google)]);
    final layoutPrefs = await _open(tester, source);
    for (final entry in calendarSearchEntries(
      source,
      layoutPrefs,
      remindsAtStart: true,
    )) {
      expect(
        find.byKey(ValueKey<String>(entry.target!)),
        findsOneWidget,
        reason: entry.title,
      );
    }
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('settings opens the source for calendars only, and closes it', (
    tester,
  ) async {
    _follow();
    final reader = FakeReader([_work]);
    await connectAccounts(keychain, [googleAccount()]);
    final source = make(google: reader);
    await _open(tester, source);
    expect(source.isOpen, isTrue);
    expect(reader.calendarReads, 1);
    expect(reader.eventReads, 0);
    await tester.pumpWidget(const SizedBox());
    expect(source.isOpen, isFalse);
  }, variant: _on(TargetPlatform.macOS));
}
