import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart' show kapyAiAvailable;
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/talk_in_build.dart';
import 'package:kapy_notes/data/check_in_prefs.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/notify/day_check_in.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/app_reminders.dart' show appReminders;
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:material_ui/material_ui.dart';

import '../app_test.dart' show MemoryStore;
import '../billing/billing_fakes.dart';
import '../fake_kapy_ai.dart';
import '../sync/fake_server.dart';
import 'fakes.dart' as fakes;

/// Kapy AI for an account the server lets talk, whose Pro is the account's.
class _TalkingAi extends FakeKapyAi {
  _TalkingAi(this.account);

  final Account account;
  final List<TalkOpening> openings = [];

  @override
  bool get isPro => account.billing?.hasPro ?? false;

  @override
  KapyTalk? startTalk(
    TalkAudio audio, {
    String? noteId,
    TalkConnector? connect,
    TalkOpening opening = TalkOpening.ask,
  }) {
    openings.add(opening);
    return null;
  }
}

typedef _App = ({_TalkingAi ai, fakes.FakeHost host, CheckInPrefs checkIn});

/// The app on an iPhone, for an account on Pro with talk time that the
/// server lets talk, with the day's question on. Built as a phone's store
/// build builds it when [store] says so (`KAPYNOTES_TALK=false`). With
/// [firstRun], the first-run steps; otherwise the list, on a device that
/// had offered the call before, in a build that carried it.
Future<_App> _launch(
  WidgetTester tester, {
  required bool store,
  bool firstRun = false,
}) async {
  final wasInBuild = talkInBuild;
  talkInBuild = !store;
  addTearDown(() => talkInBuild = wasInBuild);
  AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  final wasAvailable = kapyAiAvailable;
  kapyAiAvailable = true;
  addTearDown(() => kapyAiAvailable = wasAvailable);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final local = MemoryStore();
  if (!firstRun) {
    local.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    local.data[Onboarding.setupKey] = true;
    local.data[CheckInPrefs.storeKey] = {
      'on': true,
      'offer': 'done',
      'call': true,
      'callIntro': true,
    };
  }
  final secure = InMemorySecureStore();
  final api = FakeBillingApi()
    ..answer = () => proWithTalk(balance: const Duration(hours: 3));
  final server = FakeServer();
  Account accountOver(NotesStore notes) {
    final state = SyncState(local);
    final account = Account(
      auth: FakeAuth(),
      syncApi: (_) => FakeApi(server),
      keys: KeyStore(secure),
      notes: notes,
      state: state,
      store: local,
      tags: TagStore(local),
      tasks: TaskLibrary(
        notes: notes,
        store: local,
        state: state,
        storage: MemoryDocStorage(),
      ),
    );
    account.billing = Billing(
      session: account,
      userId: () => account.user?.id,
      token: () => account.token,
      api: (_) => api,
      store: FakePurchaseStore(),
      cache: local,
    );
    return account;
  }

  // The last open: signed in, on Pro with talk time.
  await tester.runAsync(() async {
    final notes = NotesStore(local);
    await notes.load();
    final before = accountOver(notes);
    await before.restore();
    await before.signIn(email: 'a@b.co', password: 'x');
    await before.billing!.refresh();
    expect(before.billing!.hasPro, isTrue);
    before.dispose();
  });

  final notes = NotesStore(local);
  final days = NoteDayStore(local);
  final prefs = LayoutPrefs(local);
  final shortcuts = ShortcutPrefs(local);
  prefs.load();
  shortcuts.load();
  await tester.runAsync(() async {
    await notes.load();
    await days.load();
  });
  final account = accountOver(notes);
  addTearDown(account.dispose);
  final ai = _TalkingAi(account);
  final host = fakes.FakeHost();
  final checkIn = DayCheckIn(prefs: prefs.checkIn, notes: notes, days: days);
  final reminders = appReminders(
    notes: notes,
    days: days,
    checkIn: checkIn,
    host: host,
    store: fakes.MemoryStore(),
  );
  addTearDown(reminders.dispose);

  await tester.pumpWidget(
    KapyNotesApp(
      store: local,
      notes: notes,
      rates: RatesRepository(local),
      prefs: prefs,
      shortcuts: shortcuts,
      days: days,
      account: account,
      kapyAi: ai,
      reminders: reminders,
    ),
  );
  unawaited(reminders.start());
  await _settle(tester);
  return (ai: ai, host: host, checkIn: prefs.checkIn);
}

/// Lets the account, billing and scheduler finish what they started.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.pumpAndSettle();
}

/// The day's questions waiting with the system.
List<fakes.Scheduled> _questions(fakes.FakeHost host) => [
  for (final scheduled in host.pending.values)
    if (scheduled.kind == ReminderKind.checkIn) scheduled,
];

/// Today's question, as the system hands back a press on it.
String _todaysQuestion({required bool call}) {
  final question = checkInReminders(
    today: DateTime.now(),
    minute: 21 * 60,
    answered: false,
    call: call,
  ).first;
  return question.tap.payload(
    at: DateTime.now(),
    exact: true,
    actions: question.actions,
  );
}

Finder get _capsule => find.byKey(const ValueKey('day-call-capsule'));
Finder get _callWords =>
    find.textContaining(RegExp(r'\bcall', caseSensitive: false));

const _callLine =
    'Kapy Notes can ask once a day, at a time you choose. Write a few '
    'lines, or call Kapy and just talk.';
const _writeLine =
    'Kapy Notes can ask once a day, at a time you choose. A few lines are '
    'enough, and they stay with that day.';

void main() {
  for (final store in [true, false]) {
    group(store ? 'a phone\'s store build' : 'a build that talks', () {
      testWidgets(
        'the question offers ${store ? 'Write alone' : 'Write and '
                  'Call Kapy'}',
        (tester) async {
          final app = await _launch(tester, store: store);
          expect(app.checkIn.callOffered, !store);
          final questions = _questions(app.host);
          expect(questions, isNotEmpty);
          for (final question in questions) {
            expect(question.actions, [
              ReminderAction.write,
              if (!store) ReminderAction.call,
            ]);
          }
        },
      );

      testWidgets('a tap on the question opens My day '
          '${store ? 'with no' : 'with'} Call Kapy over it', (tester) async {
        final app = await _launch(tester, store: store);
        app.host.onTap!(_todaysQuestion(call: !store), null);
        await _settle(tester);
        expect(find.text('My day'), findsWidgets);
        expect(_capsule, store ? findsNothing : findsOneWidget);
      });

      testWidgets('the first-run step '
          '${store ? 'never mentions' : 'offers'} a call', (tester) async {
        await _launch(tester, store: store, firstRun: true);
        final time = find.byKey(const ValueKey('onboarding-check-in-time'));
        for (var i = 0; i < 8 && time.evaluate().isEmpty; i++) {
          final notNow = find.byKey(const ValueKey('onboarding-not-now'));
          await tester.tap(
            notNow.evaluate().isNotEmpty
                ? notNow
                : find.byKey(const ValueKey('onboarding-primary')),
          );
          await _settle(tester);
        }
        expect(time, findsOneWidget);
        expect(find.text(store ? _writeLine : _callLine), findsOneWidget);
        if (store) expect(_callWords, findsNothing);
      });

      testWidgets('Settings › Notes has no call in it', (tester) async {
        await _launch(tester, store: store);
        final back = find.byKey(const ValueKey('note-back'));
        if (back.evaluate().isNotEmpty) await tester.tap(back);
        await _settle(tester);
        await tester.tap(find.byKey(const ValueKey('phone-account')));
        await _settle(tester);
        await tester.tap(find.byKey(const ValueKey('settings-section-notes')));
        await _settle(tester);
        expect(find.text('Each day'), findsOneWidget);
        expect(_callWords, findsNothing);
      });
    });
  }

  testWidgets('in a store build, Call Kapy pressed on a question an earlier '
      'build posted opens My day to write in, and calls nobody', (
    tester,
  ) async {
    final app = await _launch(tester, store: true);
    app.host.onTap!(_todaysQuestion(call: true), ReminderAction.call.name);
    await _settle(tester);
    expect(app.ai.openings, isEmpty);
    expect(find.text('My day'), findsWidgets);
    expect(_capsule, findsNothing);
  });
}
