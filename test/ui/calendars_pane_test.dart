import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_fakes.dart';
import '../notify/fakes.dart' as notify show MemoryStore;
import '../notify/fakes.dart' show FakeHost;

final _work = calendar(googleAccount(), 'work', 'Work', color: work);
final _team = calendar(outlookAccount, 'team', 'Team', color: team);
const _home = CalendarInfo(
  kind: CalendarKind.apple,
  accountId: deviceAccountId,
  id: 'home',
  name: 'Home',
  color: Color(0xFF5FA071),
  group: 'iCloud',
);
const _holidays = CalendarInfo(
  kind: CalendarKind.apple,
  accountId: deviceAccountId,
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

/// Settings opened on Calendars, over [source].
Future<void> _open(
  WidgetTester tester,
  CalendarSource source, {
  Brightness brightness = Brightness.dark,
  ReminderScheduler? reminders,
  bool keepsRunning = true,
  LayoutPrefs? layoutPrefs,
  Size size = const Size(1000, 1100),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = MemoryLocalStore();
  final Widget dialog = SettingsDialog(
    layoutPrefs: layoutPrefs ?? LayoutPrefs(store),
    shortcuts: ShortcutPrefs(store)..load(),
    rates: RatesRepository(store),
    notes: NotesStore(store),
    section: SettingsSection.calendars,
  );
  await tester.pumpWidget(
    CalendarScope(
      source: source,
      child: MaterialApp(
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        home: Scaffold(
          body: reminders == null
              ? dialog
              : ReminderScope(
                  reminders: reminders,
                  syncOn: () => true,
                  keepsRunning: () => keepsRunning,
                  child: dialog,
                ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// [name] in a calendar's row under its account, not in the menu bar's
/// list of the same calendars.
Finder _listed(String name) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) =>
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith(
          'calendars-calendar-',
        ),
  ),
  matching: find.text(name),
);

void main() {
  late MemorySecureStore keychain;
  late FakeDeviceCalendar apple;
  late FakeSignIn signIn;

  setUp(() async {
    keychain = MemorySecureStore();
    apple = FakeDeviceCalendar(access: PermissionState.allowed)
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
      device: withApple ? apple : null,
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
      source.prefs.deviceCalendarsOn = true;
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
        'Remind me to take notes',
        "Week start and clock follow this Mac's region.",
        'Kapy Notes only reads your calendars and never changes them.',
      ]) {
        expect(find.text(words), findsWidgets, reason: words);
      }
      expect(find.text('iCloud'), findsOneWidget, reason: 'two groups');
      expect(find.text('Google Calendar'), findsNWidgets(2));
      expect(find.text('Outlook'), findsNWidgets(2));
      expect(
        find.text(
          'Windows and Linux connect Google Calendar or Outlook below.',
        ),
        findsOneWidget,
      );
      expect(find.text('Remove'), findsNWidgets(2));
      expect(find.text(KeyringNotice.connect), findsNothing);
    }, variant: _on(TargetPlatform.macOS));
  }

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets(
      'in a window 400 wide at ${scale}x words, every row fits: '
      'the account buttons go under their words where they must',
      (tester) async {
        _follow();
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await connectAccounts(keychain, [
          googleAccount(needsReconnecting: true),
          outlookAccount,
        ]);
        final source = make(
          withApple: AppPlatform.isMacOS,
          providers: [
            testProvider(CalendarKind.google),
            testProvider(CalendarKind.outlook),
          ],
        );
        await _open(tester, source, size: const Size(400, 900));
        expect(tester.takeException(), isNull);
        for (final key in [
          'calendars-connect-google',
          'calendars-connect-outlook',
          'calendars-reconnect-${googleAccount().key}',
          'calendars-remove-${outlookAccount.key}',
        ]) {
          final button = find.byKey(ValueKey(key));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          final rect = tester.getRect(button);
          expect(rect.right, lessThanOrEqualTo(400), reason: key);
          expect(rect.left, greaterThanOrEqualTo(0), reason: key);
        }
        for (final words in [
          'Google Calendar',
          'sam@rivera.studio · Signed out',
          'Add an account',
        ]) {
          final shown = find.descendant(
            of: find.byType(SettingsGroup),
            matching: find.text(words),
          );
          expect(
            tester.renderObject<RenderParagraph>(shown.first).didExceedMaxLines,
            isFalse,
            reason: '$words is whole',
          );
        }
        if (scale == 2.0) {
          expect(
            tester
                .getTopLeft(
                  find.byKey(
                    ValueKey('calendars-reconnect-${googleAccount().key}'),
                  ),
                )
                .dy,
            greaterThan(
              tester
                  .getBottomLeft(find.text('sam@rivera.studio · Signed out'))
                  .dy,
            ),
            reason: 'under the words',
          );
        }
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      }),
    );
  }

  test('the region line names the device it is on', () {
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    for (final (platform, words) in const [
      (TargetPlatform.macOS, "Week start and clock follow this Mac's region."),
      (TargetPlatform.windows, "Week start and clock follow this PC's region."),
      (
        TargetPlatform.linux,
        "Week start and clock follow this computer's region.",
      ),
      (TargetPlatform.iOS, "Week start and clock follow this iPhone's region."),
      (
        TargetPlatform.android,
        "Week start and clock follow this phone's region.",
      ),
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      expect(regionCaption, words, reason: platform.name);
    }
  });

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
      providers: [
        testProvider(CalendarKind.google),
        testProvider(CalendarKind.outlook),
      ],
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
      findsOneWidget,
    );
  }, variant: _on(TargetPlatform.linux));

  testWidgets('turning Apple Calendar on asks macOS; refused, it points to '
      'System Settings', (tester) async {
    _follow();
    apple = FakeDeviceCalendar(grant: false)..list = [_home];
    final source = make();
    await _open(tester, source);
    expect(find.text('Home'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('calendars-apple')));
    await tester.pumpAndSettle();
    expect(apple.requests, 1);
    expect(source.prefs.deviceCalendarsOn, isFalse);
    expect(
      find.text("Kapy Notes isn't allowed to see your calendars."),
      findsOneWidget,
    );
    expect(find.text('Open System Settings'), findsOneWidget);
  }, variant: _on(TargetPlatform.macOS));

  testWidgets("an iPhone: On this iPhone with Apple Calendar, then Google "
      'Calendar and Outlook; refused, Open Settings goes to the app\'s page', (
    tester,
  ) async {
    _follow();
    var opened = 0;
    apple = FakeDeviceCalendar(grant: false)..list = [_home];
    final source = fakeSource(
      keychain: keychain,
      device: apple,
      providers: [
        testProvider(CalendarKind.google),
        testProvider(CalendarKind.outlook),
      ],
      signIn: signIn,
      permissions: Permissions(
        launcher: (_) async => fail('a phone opened a link'),
        appSettings: () async => opened++,
      ),
    );
    addTearDown(source.dispose);
    await _open(tester, source);
    expect(find.text('On this iPhone'), findsOneWidget);
    expect(find.text('On this Mac'), findsNothing);
    expect(find.text('Apple Calendar'), findsOneWidget);
    expect(find.text('iCloud and the accounts in Settings'), findsOneWidget);
    expect(
      find.text('Windows and Linux connect Google Calendar or Outlook below.'),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('calendars-connect-google')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('calendars-connect-outlook')),
      findsOneWidget,
    );
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('calendars-connect-google')))
          .dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.text('Add an account')).dy,
      ),
      reason: "a phone's two buttons go under the words",
    );

    await tester.tap(find.byKey(const ValueKey('calendars-apple')));
    await tester.pumpAndSettle();
    expect(apple.requests, 1);
    expect(find.text('Open System Settings'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('calendars-apple-open-settings')),
    );
    await tester.pumpAndSettle();
    expect(opened, 1);
  }, variant: _on(TargetPlatform.iOS));

  testWidgets("Android: On this phone with this phone's calendars, then "
      'Outlook alone', (tester) async {
    _follow();
    final phone = FakeDeviceCalendar(kind: CalendarKind.android)
      ..list = [
        const CalendarInfo(
          kind: CalendarKind.android,
          accountId: deviceAccountId,
          id: '3',
          name: 'Family',
          color: Color(0xFF5FA071),
          group: 'sam@gmail.com',
        ),
      ];
    final source = fakeSource(
      keychain: keychain,
      device: phone,
      providers: [testProvider(CalendarKind.outlook)],
      signIn: signIn,
    );
    addTearDown(source.dispose);
    await _open(tester, source);
    expect(find.text('On this phone'), findsOneWidget);
    expect(find.text("This phone's calendars"), findsOneWidget);
    expect(find.text('Google and your other accounts'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('calendars-connect-google')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('calendars-connect-outlook')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('calendars-apple')));
    await tester.pumpAndSettle();
    expect(phone.requests, 1);
    expect(source.prefs.deviceCalendarsOn, isTrue);
    expect(find.text('Family'), findsOneWidget);
  }, variant: _on(TargetPlatform.android));

  testWidgets('turning Apple Calendar on lists the Mac\'s calendars', (
    tester,
  ) async {
    _follow();
    apple = FakeDeviceCalendar()..list = [_home];
    final source = make();
    await _open(tester, source);
    await tester.tap(find.byKey(const ValueKey('calendars-apple')));
    await tester.pumpAndSettle();
    expect(source.prefs.deviceCalendarsOn, isTrue);
    expect(_listed('Home'), findsOneWidget);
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

  testWidgets('a calendar switched off from the Calendar\'s sidebar before '
      'its list moved here shows off here, after a restart too, and switches '
      'back on here', (tester) async {
    _follow();
    await connectAccounts(keychain, [googleAccount()]);
    // The sidebar's box wrote the same choice through the source, into
    // the store a restart reads again.
    final store = MemoryLocalStore();
    CalendarSource open() {
      final source = fakeSource(
        keychain: keychain,
        store: store,
        device: apple,
        signIn: signIn,
        readers: {
          googleAccount().key: FakeReader([_work]),
        },
      );
      addTearDown(source.dispose);
      return source;
    }

    open().setShown(_work, false);
    final source = open();
    await _open(tester, source);
    final row = find.byKey(ValueKey('calendars-calendar-${_work.key}'));
    expect(source.prefs.isShown(_work), isFalse);
    expect(
      tester.getSemantics(row),
      isSemantics(hasCheckedState: true, isChecked: false, label: 'Work'),
    );
    await tester.tap(find.descendant(of: row, matching: find.text('Work')));
    await tester.pumpAndSettle();
    expect(source.prefs.isShown(_work), isTrue);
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

  testWidgets(
    'a Google account connected earlier, as in a beta, that needs '
    'reconnecting says so and signs in again',
    (tester) async {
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
        withApple: AppPlatform.isMacOS || AppPlatform.isIOS,
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
      );
      await _open(tester, source);
      expect(find.text('sam@rivera.studio · Signed out'), findsOneWidget);
      expect(
        [for (final entry in calendarSearchEntries(source)) ...entry.keywords],
        contains('Google Calendar'),
        reason: 'search still finds the account that is listed',
      );
      await tester.tap(
        find.byKey(ValueKey('calendars-reconnect-${googleAccount().key}')),
      );
      await tester.pumpAndSettle();
      expect(find.text('sam@rivera.studio'), findsOneWidget);
      expect(_listed('Work'), findsOneWidget);
      expect(source.accounts.single.needsReconnecting, isFalse);
      expect(find.text('sam@rivera.studio · Signed out'), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.iOS,
    }),
  );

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
    final words = tester.widget<Text>(
      find.text(
        'Your work account needs your IT admin to allow Kapy Notes first.',
      ),
    );
    expect(
      words.style?.color,
      tester
          .element(find.byKey(const ValueKey('calendars-connect-problem')))
          .palette
          .dangerText,
    );
  }, variant: _on(TargetPlatform.windows));

  testWidgets('connecting Google says to tick both boxes on its page, and '
      'says so again when they were left unticked', (tester) async {
    _follow();
    final source = make(
      withApple: false,
      providers: [
        testProvider(CalendarKind.google),
        testProvider(CalendarKind.outlook),
      ],
    );
    signIn.hold = Completer<void>();
    signIn.failure = const CalendarAuthException(
      CalendarAuthProblem.missingAccess,
    );
    await _open(tester, source);
    await tester.tap(find.byKey(const ValueKey('calendars-connect-google')));
    await tester.pump();
    expect(find.text("Tick both boxes on Google's page"), findsOneWidget);
    expect(find.textContaining('in your browser'), findsNothing);

    signIn.hold!.complete();
    signIn.hold = null;
    await tester.pumpAndSettle();
    expect(find.text("Tick both boxes on Google's page"), findsNothing);
    expect(
      find.text(
        'Kapy Notes needs to see your calendars and events. Try again and '
        "tick both boxes on Google's page.",
      ),
      findsOneWidget,
    );
    expect(source.accounts, isEmpty);
  }, variant: _on(TargetPlatform.linux));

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
    expect(prefs.meetingDetails, isTrue, reason: 'off until turned on');
    expect(prefs.linkEarlierNotes, isFalse);
  }, variant: _on(TargetPlatform.macOS));

  testWidgets('the meeting reminder is off until turned on, last in Meeting '
      'notes, and once on says when, kept on this device', (tester) async {
    _follow();
    final store = MemoryLocalStore();
    final source = fakeSource(keychain: keychain, store: store);
    addTearDown(source.dispose);
    await _open(tester, source);
    final row = find.byKey(const ValueKey('calendars-meeting-start'));
    final when = find.byKey(const ValueKey('calendars-meeting-lead'));
    expect(find.text('Remind me to take notes'), findsOneWidget);
    expect(find.textContaining('when a meeting starts'), findsNothing);
    expect(CalendarPrefs(store).meetingReminders, isFalse);
    expect(when, findsNothing, reason: 'nothing to choose while it is off');
    expect(
      tester.getTopLeft(row).dy,
      greaterThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('calendars-link-earlier')))
            .dy,
      ),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(CalendarPrefs(store).meetingReminders, isTrue);
    expect(when, findsOneWidget);
    expect(tester.getTopLeft(when).dy, greaterThan(tester.getTopLeft(row).dy));
    expect(
      find.descendant(of: when, matching: find.text('At the start')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('calendars-meeting-lead-button')),
    );
    await tester.pumpAndSettle();
    expect(
      [
        for (final minutes in [0, 5, 10, 15, 30, 60])
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(ValueKey('calendars-meeting-lead-$minutes')),
                  matching: find.byType(Text),
                ),
              )
              .data,
      ],
      [
        'At the start',
        '5 minutes before',
        '10 minutes before',
        '15 minutes before',
        '30 minutes before',
        '1 hour before',
      ],
    );
    await tester.tap(find.byKey(const ValueKey('calendars-meeting-lead-10')));
    await tester.pumpAndSettle();
    expect(CalendarPrefs(store).meetingLead, const Duration(minutes: 10));
    expect(
      find.descendant(of: when, matching: find.text('10 minutes before')),
      findsOneWidget,
    );
    expect(
      calendarSearchEntries(
        source,
      ).firstWhere((entry) => entry.target == 'calendars-meeting-start').value,
      '10 minutes before',
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(CalendarPrefs(store).meetingReminders, isFalse);
    expect(when, findsNothing);
    expect(
      CalendarPrefs(store).meetingLead,
      const Duration(minutes: 10),
      reason: 'the choice stays for next time',
    );
  }, variant: _on(TargetPlatform.macOS));

  group('upcoming meetings in the menu bar', () {
    testWidgets('the Mac: Name and time until another is picked, under Menu '
        'bar between Show and Meeting notes, kept on this device', (
      tester,
    ) async {
      _follow();
      final store = MemoryLocalStore();
      final source = fakeSource(keychain: keychain, store: store);
      addTearDown(source.dispose);
      final layout = LayoutPrefs(MemoryLocalStore())
        ..keepRunningInBackground = true;
      await _open(tester, source, layoutPrefs: layout);
      final row = find.byKey(const ValueKey('calendars-menu-bar'));
      expect(find.text('Menu bar'), findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('Upcoming meetings')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Name and time')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(row).dy,
        greaterThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('calendars-declined')))
              .dy,
        ),
      );
      expect(
        tester.getTopLeft(row).dy,
        lessThan(
          tester
              .getTopLeft(
                find.byKey(const ValueKey('calendars-meeting-details')),
              )
              .dy,
        ),
      );
      expect(
        find.byKey(const ValueKey('calendars-menu-bar-keep-running')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('calendars-menu-bar-button')));
      await tester.pumpAndSettle();
      expect(
        [
          for (final shown in MenuBarMeetings.values)
            tester
                .widget<Text>(
                  find.descendant(
                    of: find.byKey(
                      ValueKey('calendars-menu-bar-${shown.name}'),
                    ),
                    matching: find.byType(Text),
                  ),
                )
                .data,
        ],
        ['Name and time', 'Only the time', 'Off'],
      );
      await tester.tap(
        find.byKey(const ValueKey('calendars-menu-bar-timeOnly')),
      );
      await tester.pumpAndSettle();
      expect(CalendarPrefs(store).menuBarMeetings, MenuBarMeetings.timeOnly);
      expect(
        find.descendant(of: row, matching: find.text('Only the time')),
        findsOneWidget,
      );
      expect(
        calendarSearchEntries(
          source,
        ).firstWhere((entry) => entry.target == 'calendars-menu-bar').value,
        'Only the time',
      );
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('what counts by the icon: each calendar that is on, ticked '
        'at first, only meetings with others, Appears and the time left; Off '
        'takes them away', (tester) async {
      _follow();
      await connectAccounts(keychain, [googleAccount()]);
      final source = make();
      final prefs = source.prefs
        ..deviceCalendarsOn = true
        ..setShown(_holidays, false);
      await _open(
        tester,
        source,
        layoutPrefs: LayoutPrefs(MemoryLocalStore())
          ..keepRunningInBackground = true,
      );
      Finder row(CalendarInfo calendar) =>
          find.byKey(ValueKey('calendars-menu-bar-calendar-${calendar.key}'));
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      String count() => tester
          .widget<Text>(
            find
                .descendant(
                  of: find.byKey(
                    const ValueKey('calendars-menu-bar-calendars'),
                  ),
                  matching: find.byType(Text),
                )
                .last,
          )
          .data!;
      expect(row(_home), findsOneWidget);
      expect(row(_work), findsOneWidget);
      expect(
        row(_holidays),
        findsNothing,
        reason: 'a calendar that is off in Kapy Notes is never read',
      );
      expect(count(), '2 of 2');
      expect(
        find.byKey(const ValueKey('calendars-menu-bar-calendars-note')),
        findsOneWidget,
      );

      await tap(row(_home));
      expect(prefs.inMenuBar(_home), isFalse);
      expect(prefs.inMenuBar(_work), isTrue);
      expect(count(), '1 of 2');
      expect(
        tester.getSemantics(row(_home)),
        isNot(matchesSemantics(isChecked: true)),
      );

      expect(prefs.menuBarOnlyWithOthers, isFalse);
      await tap(find.byKey(const ValueKey('calendars-menu-bar-others')));
      expect(prefs.menuBarOnlyWithOthers, isTrue);

      await tap(
        find.byKey(const ValueKey('calendars-menu-bar-appears-button')),
      );
      expect(
        [
          for (final appears in menuBarAppearances)
            tester
                .widget<Text>(
                  find.descendant(
                    of: find.byKey(
                      ValueKey(
                        'calendars-menu-bar-appears-${appears.inMinutes}',
                      ),
                    ),
                    matching: find.byType(Text),
                  ),
                )
                .data,
        ],
        [
          'A day before',
          '3 hours before',
          '1 hour before',
          '15 minutes before',
        ],
      );
      await tester.tap(
        find.byKey(const ValueKey('calendars-menu-bar-appears-60')),
      );
      await tester.pumpAndSettle();
      expect(prefs.menuBarAppears, const Duration(hours: 1));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('calendars-menu-bar-appears')),
          matching: find.text('1 hour before'),
        ),
        findsOneWidget,
      );

      expect(prefs.menuBarTimeLeft, isTrue);
      await tap(find.byKey(const ValueKey('calendars-menu-bar-left')));
      expect(prefs.menuBarTimeLeft, isFalse);
      expect(
        {
          for (final entry in calendarSearchEntries(source))
            if ((entry.target ?? '').startsWith('calendars-menu-bar-'))
              entry.title: entry.value,
        },
        {
          'Only meetings with other people': 'On',
          'Appears': '1 hour before',
          'Time left once it starts': 'Off',
        },
      );

      prefs.menuBarMeetings = MenuBarMeetings.off;
      await tester.pumpAndSettle();
      for (final key in [
        'calendars-menu-bar-calendars',
        'calendars-menu-bar-others',
        'calendars-menu-bar-appears',
        'calendars-menu-bar-left',
        'calendars-menu-bar-calendars-note',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
      }
      expect(row(_work), findsNothing);
      expect(find.byKey(const ValueKey('calendars-menu-bar')), findsOneWidget);
    }, variant: _on(TargetPlatform.macOS));

    testWidgets("its menu's lines are a computer's menu lines, as tall as "
        "the meeting reminder's beside it", (tester) async {
      _follow();
      final store = MemoryLocalStore();
      CalendarPrefs(store).meetingReminders = true;
      final source = fakeSource(keychain: keychain, store: store);
      addTearDown(source.dispose);
      final layout = LayoutPrefs(MemoryLocalStore())
        ..keepRunningInBackground = true;
      await _open(tester, source, layoutPrefs: layout);

      await tester.tap(find.byKey(const ValueKey('calendars-menu-bar-button')));
      await tester.pumpAndSettle();
      final shown = [
        for (final each in MenuBarMeetings.values)
          tester
              .getSize(find.byKey(ValueKey('calendars-menu-bar-${each.name}')))
              .height,
      ];
      await tester.tap(
        find.byKey(
          ValueKey('calendars-menu-bar-${MenuBarMeetings.values.first.name}'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('calendars-meeting-lead-button')),
      );
      await tester.pumpAndSettle();
      final lead = tester
          .getSize(find.byKey(const ValueKey('calendars-meeting-lead-0')))
          .height;
      expect(lead, 28, reason: 'a menu line beside a pointer');
      expect(shown, everyElement(lead));
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('not kept running in the menu bar, it says where they show, '
        'and Keep running leads there; Off says nothing', (tester) async {
      _follow();
      final source = fakeSource(keychain: keychain);
      addTearDown(source.dispose);
      await _open(tester, source);
      final note = find.byKey(
        const ValueKey('calendars-menu-bar-keep-running'),
      );
      expect(note, findsOneWidget);
      expect(
        find.textContaining(
          'Shows only while Kapy Notes keeps running in the menu bar.',
        ),
        findsOneWidget,
      );
      source.prefs.menuBarMeetings = MenuBarMeetings.off;
      await tester.pumpAndSettle();
      expect(note, findsNothing);
      source.prefs.menuBarMeetings = MenuBarMeetings.nameAndTime;
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('calendars-menu-bar-keep-running-link')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('keep-running-toggle')), findsOneWidget);
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('with no calendar on in Kapy Notes, there is no list, so no '
        'note about it', (tester) async {
      _follow();
      final source = fakeSource(keychain: keychain);
      addTearDown(source.dispose);
      await _open(tester, source);
      expect(find.byKey(const ValueKey('calendars-menu-bar')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('calendars-menu-bar-calendars')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('calendars-menu-bar-calendars-note')),
        findsNothing,
      );
    }, variant: _on(TargetPlatform.macOS));

    for (final (platform, heading) in [
      (TargetPlatform.windows, 'Notification area'),
      (TargetPlatform.linux, 'System tray'),
    ]) {
      testWidgets('${platform.name}: headed $heading', (tester) async {
        _follow();
        final source = fakeSource(keychain: keychain);
        addTearDown(source.dispose);
        await _open(tester, source);
        expect(find.text(heading), findsOneWidget);
        expect(find.byKey(const ValueKey('calendars-menu-bar')), findsOne);
        expect(
          calendarSearchEntries(
            source,
          ).firstWhere((entry) => entry.target == 'calendars-menu-bar').group,
          heading,
        );
      }, variant: _on(platform));
    }

    testWidgets('a phone has no menu bar, so no such row', (tester) async {
      _follow();
      final source = fakeSource(keychain: keychain, signIn: signIn);
      addTearDown(source.dispose);
      await _open(tester, source);
      expect(find.byKey(const ValueKey('calendars-menu-bar')), findsNothing);
      expect(
        calendarSearchEntries(
          source,
        ).where((entry) => entry.target == 'calendars-menu-bar'),
        isEmpty,
      );
    }, variant: _on(TargetPlatform.iOS));
  });

  group("the meeting reminder when this device can't remind", () {
    late ReminderScheduler reminders;

    setUp(() {
      reminders = ReminderScheduler(
        host: FakeHost(),
        store: notify.MemoryStore(),
        read: () => const [],
      );
      addTearDown(reminders.dispose);
    });

    Finder cantRemind() =>
        find.byKey(const ValueKey('calendars-meeting-start-cant-remind'));
    Finder row() => find.byKey(const ValueKey('calendars-meeting-start'));

    testWidgets('on while notifications are off, it says so under the row, '
        'never that other devices will, and off says nothing', (tester) async {
      _follow();
      await reminders.askPermission();
      reminders.canNotify.value = false;
      final source = fakeSource(keychain: keychain)
        ..prefs.meetingReminders = true;
      addTearDown(source.dispose);
      await _open(tester, source, reminders: reminders);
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
      expect(find.textContaining('other devices'), findsNothing);
      expect(find.text('Open System Settings'), findsOneWidget);
      expect(
        tester.getRect(cantRemind()).top,
        greaterThanOrEqualTo(tester.getRect(row()).bottom),
      );
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(cantRemind(), findsNothing);
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('turning it on asks for permission the first time only, and '
        'a refusal shows the line', (tester) async {
      _follow();
      final host = FakeHost()..permitted = false;
      final asking = ReminderScheduler(
        host: host,
        store: notify.MemoryStore(),
        read: () => const [],
      );
      addTearDown(asking.dispose);
      final source = fakeSource(keychain: keychain);
      addTearDown(source.dispose);
      await _open(tester, source, reminders: asking);
      expect(host.asked, 0, reason: 'opening Settings asks nothing');
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(source.prefs.meetingReminders, isTrue);
      expect(host.asked, 1);
      expect(cantRemind(), findsOneWidget);
      await tester.tap(row());
      await tester.pumpAndSettle();
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(host.asked, 1, reason: 'asked once per install');
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('turning it off never asks for permission', (tester) async {
      _follow();
      final host = FakeHost()..permitted = false;
      final asking = ReminderScheduler(
        host: host,
        store: notify.MemoryStore(),
        read: () => const [],
      );
      addTearDown(asking.dispose);
      final source = fakeSource(keychain: keychain)
        ..prefs.meetingReminders = true;
      addTearDown(source.dispose);
      await _open(tester, source, reminders: asking);
      await tester.tap(row());
      await tester.pumpAndSettle();
      expect(source.prefs.meetingReminders, isFalse);
      expect(host.asked, 0);
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('on while this Mac can remind, nothing is said until it '
        "can't", (tester) async {
      _follow();
      await reminders.askPermission();
      final source = fakeSource(keychain: keychain)
        ..prefs.meetingReminders = true;
      addTearDown(source.dispose);
      await _open(tester, source, reminders: reminders);
      expect(cantRemind(), findsNothing);
      reminders.canNotify.value = false;
      await tester.pumpAndSettle();
      expect(cantRemind(), findsOneWidget);
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('Linux, not kept running: Keep running… shows that switch in '
        'General', (tester) async {
      _follow();
      final source = fakeSource(keychain: keychain)
        ..prefs.meetingReminders = true;
      addTearDown(source.dispose);
      await _open(tester, source, reminders: reminders, keepsRunning: false);
      expect(
        find.text(
          'Kapy Notes needs to be running on this computer to remind you.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep running…'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('keep-running-toggle')), findsOneWidget);
    }, variant: _on(TargetPlatform.linux));
  });

  testWidgets('every search entry lands on a row in the pane', (tester) async {
    _follow();
    final source = make(
      providers: [
        testProvider(CalendarKind.google),
        testProvider(CalendarKind.outlook),
      ],
    );
    await _open(tester, source);
    for (final entry in calendarSearchEntries(source)) {
      expect(
        find.byKey(ValueKey<String>(entry.target!)),
        findsOneWidget,
        reason: entry.title,
      );
    }
  }, variant: _on(TargetPlatform.macOS));

  for (final (platform, kind, group, title, screen) in [
    (
      TargetPlatform.macOS,
      CalendarKind.apple,
      'On this Mac',
      'Apple Calendar',
      null,
    ),
    (
      TargetPlatform.iOS,
      CalendarKind.apple,
      'On this iPhone',
      'Apple Calendar',
      null,
    ),
    (
      TargetPlatform.iOS,
      CalendarKind.apple,
      'On this iPad',
      'Apple Calendar',
      const Size(2048, 2732),
    ),
    (
      TargetPlatform.android,
      CalendarKind.android,
      'On this phone',
      "This phone's calendars",
      null,
    ),
    (
      TargetPlatform.android,
      CalendarKind.android,
      'On this tablet',
      "This tablet's calendars",
      const Size(2560, 1600),
    ),
  ]) {
    testWidgets('search finds "$title" under "$group", as the pane heads it '
        '(KAP-981)', (tester) async {
      _follow();
      if (screen != null) {
        tester.view.display.size = screen;
        tester.view.display.devicePixelRatio = 2;
        addTearDown(tester.view.display.reset);
      }
      final source = fakeSource(
        keychain: keychain,
        device: FakeDeviceCalendar(kind: kind),
        signIn: signIn,
      );
      addTearDown(source.dispose);
      await _open(tester, source);
      expect(find.text(group), findsOneWidget);
      final entry = calendarSearchEntries(
        source,
      ).singleWhere((entry) => entry.target == 'calendars-apple');
      expect(entry.group, group);
      expect(entry.title, title);
      expect(entry.keywords, containsAll(['iPad', 'tablet']));
    }, variant: _on(platform));
  }

  group('Google Calendar and Outlook', () {
    List<CalendarProvider> both() => [
      testProvider(CalendarKind.google),
      testProvider(CalendarKind.outlook),
    ];

    List<String> searchWords(CalendarSource source) => [
      ...SettingsSection.calendars.keywords,
      for (final entry in calendarSearchEntries(source)) ...[
        entry.title,
        ...entry.keywords,
      ],
    ];

    testWidgets(
      'a computer, an iPhone and an iPad offer both, and search finds them',
      (tester) async {
        _follow();
        final source = make(
          withApple: AppPlatform.isMacOS || AppPlatform.isIOS,
          providers: both(),
        );
        await _open(tester, source);
        expect(
          find.byKey(const ValueKey('calendars-connect-google')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('calendars-connect-outlook')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Windows and Linux connect Google Calendar or Outlook below.',
          ),
          AppPlatform.isMacOS ? findsOneWidget : findsNothing,
        );
        expect(
          searchWords(source),
          containsAll(['Google Calendar', 'Outlook']),
        );
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('a build with no Google client id leaves Google out', (
      tester,
    ) async {
      _follow();
      final source = make(providers: [testProvider(CalendarKind.outlook)]);
      await _open(tester, source);
      expect(
        find.byKey(const ValueKey('calendars-connect-google')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('calendars-connect-outlook')),
        findsOneWidget,
      );
      expect(
        find.text('Windows and Linux connect Outlook below.'),
        findsOneWidget,
      );
    }, variant: _on(TargetPlatform.macOS));

    test('search knows the section and Add an account by Google', () {
      expect(SettingsSection.calendars.keywords, contains('Google Calendar'));
      final source = make(providers: both());
      final add = calendarSearchEntries(
        source,
      ).singleWhere((entry) => entry.title == 'Add an account');
      expect(add.keywords, containsAll(['Google', 'Google Calendar']));
    });

    testWidgets('a Google account signed out in a build with no Google client '
        'id is listed, with Reconnect that does nothing', (tester) async {
      _follow();
      await connectAccounts(keychain, [googleAccount(needsReconnecting: true)]);
      final source = make(providers: [testProvider(CalendarKind.outlook)]);
      await _open(tester, source);
      expect(find.text('sam@rivera.studio · Signed out'), findsOneWidget);
      final reconnect = tester.widget<SettingsRowButton>(
        find.byKey(ValueKey('calendars-reconnect-${googleAccount().key}')),
      );
      expect(reconnect.onPressed, isNull);
      expect(
        find.byKey(const ValueKey('calendars-connect-outlook')),
        findsOneWidget,
      );
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('a Mac build with no account to connect points nowhere '
        'below', (tester) async {
      _follow();
      final source = make();
      await _open(tester, source);
      expect(source.providers, isEmpty);
      expect(find.textContaining('Windows and Linux connect'), findsNothing);
    }, variant: _on(TargetPlatform.macOS));

    testWidgets('connecting Google lists the account and its calendars', (
      tester,
    ) async {
      _follow();
      signIn.answer = (
        account: googleAccount(),
        tokens: CalendarTokens(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAt: DateTime.utc(2100),
        ),
      );
      final source = make(providers: both());
      await _open(tester, source);
      await tester.tap(find.byKey(const ValueKey('calendars-connect-google')));
      await tester.pumpAndSettle();
      expect(source.accounts, [googleAccount()]);
      expect(find.text('sam@rivera.studio'), findsOneWidget);
      expect(_listed('Work'), findsOneWidget);
    }, variant: _on(TargetPlatform.linux));
  });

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
